# Lowering / calls — variable resolution + call dispatch + method calls.
# Includes the ~25 fast-path specializations (typed array calls,
# StringBuffer calls, known C calls), the inline-iterator path, the
# direct static-method path, and lower_puts / lower_print.
#
# Depends on pass_registry.w, types.w, literals.w, ops.w, monomorphize.w,
# blocks.w, control_flow.w. This file deliberately has no `use`
# directives — see pass_registry.w.


# Kwargs at a call site are NOT expanded positionally: the parser's
# from_kwargs hash literal lowers as ONE runtime-marked hash argument
# (literals.w), and keyword-param callees rebind it by name at entry
# (the w_kwargs_remap12 prologue in definitions.w). Callees without
# keyword params receive the group as an ordinary trailing hash — the
# `options = {}` collapse. This matches the tree-walking interpreter.
-> call_args_has_kwargs?(args)
  if args == nil || args.size() == 0
    return false
  last = args[args.size() - 1]
  last != nil && is_ast_node?(last) && ast_kind(last) == :hash_literal && last.from_kwargs == true

# -- Calls --

-> call_has_ast_block?(node)
  block = node.block
  block != nil && is_ast_node?(block)

# Source-level `block?` reads the closure slot owned by the current method
# frame. Methods that only query (and never yield) still receive this slot via
# method_yield_block_name's analysis. The value is already a WValue closure or
# nil, so presence lowers to one tag-independent integer comparison and needs
# no runtime helper. `block_given?` reaches this helper as a compatibility
# alias at the two dispatch sites below.
-> lower_block_present(ctx)
  block_name = ctx[:yield_block_name]
  if block_name == nil
    return typed_value(:i1, "0")
  block_tv = lower_var(ctx, Tungsten:AST:Var.new(block_name))
  block_reg = ensure_i64_value(ctx[:func], block_tv)
  present = next_temp(ctx[:func])
  emit_wire_icmp_i64(ctx[:func], block_reg, "ne", w_nil.to_s(), present)
  typed_value(:i1, present)

-> name_is_local_var?(wfn, ctx, name)
  if wfn[:var_slots] != nil && wfn[:var_slots][name] != nil
    return true
  if ctx[:bindings] != nil && ctx[:bindings][name] != nil
    return true
  if ctx[:unboxed_vars] != nil && ctx[:unboxed_vars][name] != nil
    return true
  params = wfn[:params]
  nparams = params.size()
  i = 0
  while i < nparams
    if params[i] == name
      return true
    i += 1
  if ctx[:mod][:top_level_vars] != nil && ctx[:mod][:top_level_vars][name] == true
    return true
  false

# Guard one typed-array argument whose element width the call site could not
# prove. A callee declared `(i64[])` compiles its body against an 8-byte
# element stride, but the argument crosses as a plain WValue handle — LLVM
# sees `i64` either way — so handing it a 32-bit-element array silently writes
# 8-byte elements into 4-byte slots and past the end of the allocation.
#
# Emitted ONLY where the width is genuinely unknown at compile time: when the
# argument's inferred type already matches the declaration, or the declaration
# pins no element width, this returns the register untouched and costs nothing.
# The statically-decidable mismatch is rejected outright by lowering instead
# (E_LOWER_TYPED_ARG_MISMATCH).
-> guard_typed_array_arg(ctx, arg_reg, declared_type, actual_type, fn_name, index)
  if declared_type == nil
    return arg_reg
  # canonical_signature_type, not normalize_type_symbol: a declared parameter
  # arrives in the parser's spelling (`:"i64[]"`) while inference produces
  # `:typed_array_i64`, and only the former collapses both onto one symbol.
  dt = canonical_signature_type(declared_type)
  if !is_typed_array_type?(dt)
    return arg_reg
  # `Array` / bool arrays pin no element stride worth checking here.
  if dt in (:typed_array :typed_array_bool)
    return arg_reg
  if actual_type != nil && canonical_signature_type(actual_type) == dt
    return arg_reg
  wfn = ctx[:func]
  want_poly = 0
  if dt == :typed_array_w64
    want_poly = 1
  site = "" + fn_name + ": argument " + (index + 1).to_s() + " is declared " + type_symbol_display(dt)
  site_tv = lower_string(ctx, Tungsten:AST:String.new(site))
  site_reg = ensure_i64_value(wfn, site_tv)
  ctx[:mod][:ccall_fns]["w_check_array_ebits"] = 4
  checked = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [arg_reg, typed_array_element_bits(dt).to_s(), want_poly.to_s(), site_reg], nil, nil, "w_check_array_ebits", nil, nil, checked)
  checked

# Pointer operand for asm-backed kernels: a typed array yields its
# start-corrected element-0 data address; an explicitly machine-typed
# value (`## i64`/`## u64` or a raw temp — an address the caller derived,
# e.g. a masked wvalue_bits limb base) passes through unboxed. Boxed
# `:int` deliberately does NOT qualify: a promotable int's payload is not
# an address, and unboxing it raw is the classic BigInt-pointer bug.
-> asm_ptr_operand(ctx, arg)
  wfn = ctx[:func]
  at = infer_type(arg, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
  tv = lower_expression(ctx, arg)
  if at != nil && (is_i64_type(at) || is_u64_type(at) || at == :raw_int)
    return ensure_raw_machine_int(wfn, tv, :i64, at)
  handle = ensure_i64_value(wfn, tv)
  t = next_temp(wfn)
  emit_wire_arr_data_ptr(wfn, handle, t)
  t

-> lower_call(ctx, node)
  wfn = ctx[:func]
  name = node.name
  receiver = node.receiver
  args = node.args

  if ctx[:specialized_callback] != nil && ctx[:specialized_callback][:sites][node] == true
    return lower_callback_invocation(ctx, node, ctx[:specialized_callback])
  if ctx[:callback_sites] != nil && ctx[:callback_sites][node] != nil
    cb = ctx[:callback_sites][node]
    if cb[:callee] != nil
      return lower_callback_consumer(ctx, node, cb)
    return lower_callback_invocation(ctx, node, cb)

  # `f(1, _)` — explicit partial application (see placeholder_lambda_for_call).
  placeholder_lambda = placeholder_lambda_for_call(ctx, node)
  if placeholder_lambda != nil
    return lower_expression(ctx, placeholder_lambda)

  # Parenthesized block-presence query. The paren-less form is a :var and is
  # handled in lower_var; keeping both routes on one helper pins AST parity.
  if receiver == nil && name in ("block?" "block_given?") && args != nil && args.size() == 0 && node.block == nil
    return lower_block_present(ctx)

  # Prefix Σ(f, range) is the same sum as (range)/Σ(f). The parser has
  # already turned a polynomial body into a one-parameter block; the
  # pipeline lowering owns both the Faulhaber closed form and the loop
  # fallback. One argument is the same bounds error the interpreter raises.
  if receiver == nil && name == "Σ" && node.block == nil
    if args == nil || args.size() != 2 || !is_ast_node?(args[0]) || ast_kind(args[0]) != :block
      raise compile_error_for_node(:E_LOWER_UNKNOWN_FN, "Σ needs bounds: Σ(2x² + x, 1..10) or (1..10)/Σ(2x² + x)", ctx[:source_path], node)
    pipe = Tungsten:AST:Calc.new("sum", Tungsten:AST:Map.new(args[1], args[0], :map), :auto)
    return lower_pipeline(ctx, pipe)

  # Compiler-generated typed-overload dispatch. These calls never appear in
  # user AST: definitions.w synthesizes them only after it has selected the
  # exact worker set for a class. Keep both operations out of dynamic method
  # dispatch — the former calls the runtime ancestry primitive directly and
  # the latter calls the already-known internal worker symbol.
  if name in ("__compiler_overload_is_a" "__compiler_overload_worker")
    marker = ast_get(node, :compiler_intrinsic)
    expected_marker = :overload_is_a
    if name == "__compiler_overload_worker"
      expected_marker = :overload_worker
    if marker != expected_marker
      raise compile_error_for_node(:E_LOWER_RESERVED_INTRINSIC, "reserved compiler intrinsic '" + name + "'", ctx[:source_path], node)

  if name == "__compiler_overload_is_a" && receiver == nil && args != nil && args.size() == 2
    # Exact-tag gate (B3): a type name whose membership test is
    # provably equivalent to a NaN-box tag compare for ALL values lowers
    # to the inline compare instead of the `w_value_is_a` ancestry call
    # (which is `nounwind`-only and thus an optimization barrier). Every
    # other name — including `Number` and the other tower bases — keeps
    # the ancestry call, which is what preserves the `(Number)` catch-all
    # arm. Admission and the subclass scope rule live in
    # overload_exact_tag_test (lowering/types.w); the interpreter carries
    # a hand-copied mirror (interpreter.w, overload_matches_args?).
    tag_entry = nil
    gate_type_name = ""
    if is_ast_node?(args[1]) && ast_kind(args[1]) == :string
      gate_type_name = "" + args[1].value
      tag_entry = overload_exact_tag_test(ctx[:mod], gate_type_name)
    # --tags report: one row per lowered overload gate. Side data only —
    # never read by content hashing or emission, so identity holds.
    gate_route = :ancestry
    gate_reason = :not_in_table
    if tag_entry != nil
      gate_route = :exact_tag
      gate_reason = nil
    elsif gate_type_name != "" && overload_exact_tag_entry(gate_type_name) != nil
      gate_reason = :subclassed
    if ctx[:mod][:tag_report_gates] == nil
      ctx[:mod][:tag_report_gates] = []
    ctx[:mod][:tag_report_gates].push({class_name: ctx[:class_name], type_name: gate_type_name, route: gate_route, reason: gate_reason})
    if tag_entry != nil && tag_entry[:shape] == :top_tag
      recv_tv = lower_expression(ctx, args[0])
      recv_reg = ensure_i64_value(wfn, recv_tv)
      masked = next_temp(wfn)
      emit_wire_and_i64(wfn, recv_reg, tag_entry[:mask], masked)
      cmp = next_temp(wfn)
      emit_wire_icmp_i64(wfn, masked, "eq", tag_entry[:tag], cmp)
      return typed_value(:i1, cmp)
    recv_tv = lower_expression(ctx, args[0])
    type_tv = lower_expression(ctx, args[1])
    recv_reg = ensure_i64_value(wfn, recv_tv)
    type_reg = ensure_i64_value(wfn, type_tv)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [recv_reg, type_reg], nil, nil, "w_value_is_a", nil, nil, temp)
    return typed_value(:i64, temp)

  if name == "__compiler_overload_worker" && receiver == nil && args != nil && args.size() >= 2
    target_node = args[0]
    if ast_kind(target_node) != :string
      << "internal overload worker target must be a string literal"
      exit(1)
    target = target_node.value
    call_args = []
    nargs = args.size()
    i = 1
    while i < nargs
      arg_tv = lower_expression(ctx, args[i])
      call_args.push(ensure_i64_value(wfn, arg_tv))
      i += 1
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, call_args, nil, nil, target, nil, nil, temp)
    return typed_value(:i64, temp)

  # Low-level WValue bit casts used by source-defined packed value classes.
  # Both representations are LLVM i64, so these are deliberately emit-free:
  # `wvalue_bits` exposes an arbitrary boxed value as a raw machine integer,
  # while `wvalue_from_bits` marks a raw bit pattern as an already-boxed
  # WValue. Keeping this boundary in the compiler lets packed constructors
  # move into core/*.w without replacing one runtime implementation with a
  # one-line C identity helper.
  if name == "wvalue_bits" && receiver == nil && args != nil && args.size() == 1
    value = lower_expression(ctx, args[0])
    return typed_value(:raw_i64, ensure_i64_value(wfn, value))

  if name == "wvalue_from_bits" && receiver == nil && args != nil && args.size() == 1
    return typed_value(:i64, lower_machine_int_expression(ctx, args[0], :i64))

  # Carry-primitive intrinsic: `mulhi(a, b)` = high 64 bits of the unsigned
  # 64x64->128 product, lowered to a single UMULH (arm64) / MULX (x86). Builtin
  # because the surface can't express the high half of a wide multiply; it's the
  # keystone for fast multi-word bignum (SSA / Montgomery). Returns :raw_i64.
  if name == "mulhi" && receiver == nil && args != nil && args.size() == 2
    a_raw = lower_machine_int_expression(ctx, args[0], :u64)
    b_raw = lower_machine_int_expression(ctx, args[1], :u64)
    t = next_temp(wfn)
    emit_wire_mulhi_u64(wfn, a_raw, b_raw, t)
    return typed_value(:raw_i64, t)

  # Carry-primitives `addcarry(a,b)` / `subborrow(a,b)` = the carry-out / borrow-out
  # (0 or 1) of a+b / a-b, lowered via i128 so LLVM threads the carry in the flag
  # (ADDS/ADCS, SUBS/SBCS) instead of CMP/CSET. Drop-in for the `(s < a)` carry
  # idiom in multi-word add/sub. Returns :raw_i64.
  if name == "addcarry" && receiver == nil && args != nil && args.size() == 2
    a_raw = lower_machine_int_expression(ctx, args[0], :u64)
    b_raw = lower_machine_int_expression(ctx, args[1], :u64)
    t = next_temp(wfn)
    emit_wire_addcarry_u64(wfn, a_raw, b_raw, t)
    return typed_value(:raw_i64, t)
  if name == "subborrow" && receiver == nil && args != nil && args.size() == 2
    a_raw = lower_machine_int_expression(ctx, args[0], :u64)
    b_raw = lower_machine_int_expression(ctx, args[1], :u64)
    t = next_temp(wfn)
    emit_wire_subborrow_u64(wfn, a_raw, b_raw, t)
    return typed_value(:raw_i64, t)

  # POC: inline-asm feasibility — asm_add(a,b) = a+b via an LLVM inline-asm ADD.
  if name == "asm_add" && receiver == nil && args != nil && args.size() == 2
    a_raw = lower_machine_int_expression(ctx, args[0], :u64)
    b_raw = lower_machine_int_expression(ctx, args[1], :u64)
    t = next_temp(wfn)
    emit_wire_asm_add_test(wfn, a_raw, b_raw, t)
    return typed_value(:raw_i64, t)

  # arr_data_ptr(u64arr) → raw data-base pointer as i64.
  if name == "arr_data_ptr" && receiver == nil && args != nil && args.size() == 1
    av = lower_expression(ctx, args[0])
    t = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, av[:value], t)
    return typed_value(:raw_i64, t)

  # asm_add_n(out, a, b, n): out[0..n) = a[0..n) + b[0..n) via a flag-threaded adc
  # loop; returns the carry-out. POC for hand-asm bignum basecase.
  if name == "asm_add_n" && receiver == nil && args != nil && args.size() == 4
    ov = lower_expression(ctx, args[0])
    av = lower_expression(ctx, args[1])
    bv = lower_expression(ctx, args[2])
    nv = lower_expression(ctx, args[3])
    nt = infer_type(args[3], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    nraw = ensure_raw_machine_int(wfn, nv, :i64, nt)
    to = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, ov[:value], to)
    ta = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, av[:value], ta)
    tb = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, bv[:value], tb)
    tc = next_temp(wfn)
    emit_wire_asm_add_n(wfn, ta, tb, nraw, to, tc)
    return typed_value(:raw_i64, tc)

  # POC: NEON SIMD 2-lane umull — asm_neon_umull(out, a, b, npairs): for each i,
  # out[2i],out[2i+1] = (u32 lanes of a[i]) * (u32 lanes of b[i]) via NEON umull
  # (32x32->64, 2 lanes). a/b are u64[npairs] (2 packed u32 each), out u64[2*npairs].
  # Proves Tungsten can emit working vector inline asm.
  if name == "asm_neon_umull" && receiver == nil && args != nil && args.size() == 4
    ov = lower_expression(ctx, args[0])
    av = lower_expression(ctx, args[1])
    bv = lower_expression(ctx, args[2])
    nv = lower_expression(ctx, args[3])
    nt = infer_type(args[3], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    nraw = ensure_raw_machine_int(wfn, nv, :i64, nt)
    to = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, ov[:value], to)
    ta = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, av[:value], ta)
    tb = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, bv[:value], tb)
    tc = next_temp(wfn)
    emit_wire_asm_neon_umull(wfn, ta, tb, nraw, to, tc)
    return typed_value(:raw_i64, tc)

  # POC: NEON SIMD 2-lane Montgomery modmul — asm_neon_redc(out, a, b, npairs):
  # out[i] lanes = REDC(a[i]*b[i]) mod p=998244353 (119*2^23+1), 2 u32 lanes/elem.
  # Proves a full SIMD modular multiply (umull + Montgomery reduce, all in NEON).
  if name == "asm_neon_redc" && receiver == nil && args != nil && args.size() == 4
    ov = lower_expression(ctx, args[0])
    av = lower_expression(ctx, args[1])
    bv = lower_expression(ctx, args[2])
    nv = lower_expression(ctx, args[3])
    nt = infer_type(args[3], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    nraw = ensure_raw_machine_int(wfn, nv, :i64, nt)
    to = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, ov[:value], to)
    ta = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, av[:value], ta)
    tb = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, bv[:value], tb)
    tc = next_temp(wfn)
    emit_wire_asm_neon_redc(wfn, ta, tb, nraw, to, tc)
    return typed_value(:raw_i64, tc)

  # NEON SIMD 4-lane Montgomery modmul / modadd / modsub mod p=998244353.
  # *4(out, a, b, npairs): each pair = 2 u64 elems (4 packed u32). out=u64[npairs].
  if (name == "asm_neon_redc4" || name == "asm_neon_madd4" || name == "asm_neon_msub4") && receiver == nil && args != nil && args.size() == 4
    ov = lower_expression(ctx, args[0])
    av = lower_expression(ctx, args[1])
    bv = lower_expression(ctx, args[2])
    nv = lower_expression(ctx, args[3])
    nt = infer_type(args[3], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    nraw = ensure_raw_machine_int(wfn, nv, :i64, nt)
    to = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, ov[:value], to)
    ta = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, av[:value], ta)
    tb = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, bv[:value], tb)
    tc = next_temp(wfn)
    if name == "asm_neon_madd4"
      emit_wire_asm_neon_madd4(wfn, ta, tb, nraw, to, tc)
    elsif name == "asm_neon_msub4"
      emit_wire_asm_neon_msub4(wfn, ta, tb, nraw, to, tc)
    else
      emit_wire_asm_neon_redc4(wfn, ta, tb, nraw, to, tc)
    return typed_value(:raw_i64, tc)

  # NEON whole-butterfly DIT NTT stage — asm_neon_ntt_stage(v, stw, nblocks, halfq):
  # Fast C runtime intrinsics for core AST field/kind/location accessors when
  # the AST schema is loaded (`slab_offset_for_id` is defined in the module).
  # Preserves the Tungsten definitions in ast.w for Stage 0 C VM, --interpret,
  # and --ruby without needing new ccall stubs.
  if receiver == nil && node.block == nil && args != nil && ctx[:mod][:known_fn_defs]["slab_offset_for_id"] != nil && !name_is_local_var?(wfn, ctx, name)
    if name == "ast_get" && args.size() == 2
      n_tv = lower_expression(ctx, args[0])
      n_reg = ensure_i64_value(wfn, n_tv)
      s_tv = lower_expression(ctx, args[1])
      s_reg = ensure_i64_value(wfn, s_tv)
      t = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [n_reg, s_reg], nil, nil, "w_ast_get", nil, nil, t)
      return typed_value(:i64, t)
    if name == "ast_set" && args.size() == 3
      n_tv = lower_expression(ctx, args[0])
      n_reg = ensure_i64_value(wfn, n_tv)
      s_tv = lower_expression(ctx, args[1])
      s_reg = ensure_i64_value(wfn, s_tv)
      v_tv = lower_expression(ctx, args[2])
      v_reg = ensure_i64_value(wfn, v_tv)
      t = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [n_reg, s_reg, v_reg], nil, nil, "w_ast_set", nil, nil, t)
      return typed_value(:i64, t)
    if name == "ast_kind" && args.size() == 1
      n_tv = lower_expression(ctx, args[0])
      n_reg = ensure_i64_value(wfn, n_tv)
      t = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [n_reg], nil, nil, "w_ast_kind", nil, nil, t)
      return typed_value(:i64, t)
    if name == "is_ast_node?" && args.size() == 1
      n_tv = lower_expression(ctx, args[0])
      n_reg = ensure_i64_value(wfn, n_tv)
      t = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [n_reg], nil, nil, "w_is_ast_node", nil, nil, t)
      return typed_value(:i64, t)
    if name == "ast_children" && args.size() == 1
      n_tv = lower_expression(ctx, args[0])
      n_reg = ensure_i64_value(wfn, n_tv)
      t = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [n_reg], nil, nil, "w_ast_children", nil, nil, t)
      return typed_value(:i64, t)
    if (name == "location_line" || name == "location_col") && args.size() == 1
      r_tv = lower_expression(ctx, args[0])
      r_reg = ensure_i64_value(wfn, r_tv)
      t = next_temp(wfn)
      c_fn = name == "location_line" ? "w_location_line" : "w_location_col"
      emit_wire_call_direct_i64(wfn, nil, [r_reg], nil, nil, c_fn, nil, nil, t)
      return typed_value(:i64, t)

  # v=coeffs 4xu32/16B, stw=per-stage twiddles, nblocks=llen/len, halfq=half/4.
  if name == "asm_neon_ntt_stage" && receiver == nil && args != nil && args.size() == 4
    vv = lower_expression(ctx, args[0])
    wv = lower_expression(ctx, args[1])
    nbv = lower_expression(ctx, args[2])
    nbt = infer_type(args[2], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    nbr = ensure_raw_machine_int(wfn, nbv, :i64, nbt)
    hqv = lower_expression(ctx, args[3])
    hqt = infer_type(args[3], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    hqr = ensure_raw_machine_int(wfn, hqv, :i64, hqt)
    tvp = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, vv[:value], tvp)
    ttwp = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, wv[:value], ttwp)
    tc = next_temp(wfn)
    emit_wire_asm_neon_ntt_stage(wfn, hqr, nbr, tc, ttwp, tvp)
    return typed_value(:raw_i64, tc)

  # Scalar Goldilocks radix-4 DIF NTT stage — asm_gold_stage(v, stw, nblocks, q):
  # v = u64 coeffs; stw = per-stage twiddles prepacked 3/group (w1,w2,w3 for
  # p=0..q-1, consecutive). For each of nblocks blocks (block = 4*q coeffs):
  #   for group p<q: i0=base+p, i1=i0+q, i2=i0+2q, i3=i0+3q (u64 indices)
  #   t0=x0+x2; t1=x0-x2; t2=x1+x3; t3=mulI(x1-x3) [mulI = *2^48 shift-reduce];
  #   y0=t0+t2; y1=t1-t3; y2=t0-t2; y3=t1+t3;
  #   v[i0]=y0; v[i1]=y1*w1; v[i2]=y2*w2; v[i3]=y3*w3.  P=2^64-2^32+1.
  if name == "asm_gold_stage" && receiver == nil && args != nil && args.size() == 4
    vv = lower_expression(ctx, args[0])
    wv = lower_expression(ctx, args[1])
    nbv = lower_expression(ctx, args[2])
    nbt = infer_type(args[2], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    nbr = ensure_raw_machine_int(wfn, nbv, :i64, nbt)
    qv = lower_expression(ctx, args[3])
    qt = infer_type(args[3], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    qr = ensure_raw_machine_int(wfn, qv, :i64, qt)
    tvp = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, vv[:value], tvp)
    ttwp = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, wv[:value], ttwp)
    tc = next_temp(wfn)
    emit_wire_asm_gold_stage(wfn, qr, nbr, tc, ttwp, tvp)
    return typed_value(:raw_i64, tc)

  # Scalar Goldilocks radix-4 DIT (inverse) NTT stage —
  # asm_gold_stage_inv(v, stw, iv, nblocks, q): stw = inverse twiddles 3/group,
  # iv[0] = iinv (= I^-1). For each block (4*q coeffs), each group p<q:
  #   a0=x0; a1=x1*w1; a2=x2*w2; a3=x3*w3 (twiddle FIRST);
  #   t0=a0+a2; t1=a0-a2; t2=a1+a3; t3=gmul(a1-a3, iinv);
  #   v[i0]=t0+t2; v[i1]=t1-t3; v[i2]=t0-t2; v[i3]=t1+t3.  P=2^64-2^32+1.
  if name == "asm_gold_stage_inv" && receiver == nil && args != nil && args.size() == 5
    vv = lower_expression(ctx, args[0])
    wv = lower_expression(ctx, args[1])
    ivv = lower_expression(ctx, args[2])
    nbv = lower_expression(ctx, args[3])
    nbt = infer_type(args[3], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    nbr = ensure_raw_machine_int(wfn, nbv, :i64, nbt)
    qv = lower_expression(ctx, args[4])
    qt = infer_type(args[4], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    qr = ensure_raw_machine_int(wfn, qv, :i64, qt)
    tvp = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, vv[:value], tvp)
    ttwp = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, wv[:value], ttwp)
    tivp = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, ivv[:value], tivp)
    tc = next_temp(wfn)
    emit_wire_asm_gold_stage_inv(wfn, qr, tivp, nbr, tc, ttwp, tvp)
    return typed_value(:raw_i64, tc)

  # NEON SIMD 2-lane Goldilocks add — asm_neon_gadd2(out, a, b, npairs):
  # out[2i,2i+1] = gadd(a[..],b[..]) mod P=2^64-2^32+1, 2 u64 lanes/op.
  if name == "asm_neon_gadd2" && receiver == nil && args != nil && args.size() == 4
    ov = lower_expression(ctx, args[0])
    av = lower_expression(ctx, args[1])
    bv = lower_expression(ctx, args[2])
    nv = lower_expression(ctx, args[3])
    nt = infer_type(args[3], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    nraw = ensure_raw_machine_int(wfn, nv, :i64, nt)
    to = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, ov[:value], to)
    ta = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, av[:value], ta)
    tb = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, bv[:value], tb)
    tc = next_temp(wfn)
    emit_wire_asm_neon_gadd2(wfn, ta, tb, nraw, to, tc)
    return typed_value(:raw_i64, tc)

  # asm_add_no(out, oo, a, ao, b, bo, n): offset add_n; adc loop; returns carry.
  # Pointer operands accept BOTH typed arrays (data address extracted here)
  # and raw machine-int addresses (`## i64` limb bases from wvalue_bits
  # masking — the BigInt kernel shape). A raw value passes through verbatim.
  if name == "asm_add_no" && receiver == nil && args != nil && args.size() == 7
    oor = lower_machine_int_expression(ctx, args[1], :i64)
    aor = lower_machine_int_expression(ctx, args[3], :i64)
    bor = lower_machine_int_expression(ctx, args[5], :i64)
    nraw = lower_machine_int_expression(ctx, args[6], :i64)
    to = asm_ptr_operand(ctx, args[0])
    ta = asm_ptr_operand(ctx, args[2])
    tb = asm_ptr_operand(ctx, args[4])
    tc = next_temp(wfn)
    emit_wire_asm_add_no(wfn, aor, ta, bor, tb, nraw, oor, to, tc)
    return typed_value(:raw_i64, tc)

  # asm_{add,sub}_uneq(out, a, alen, b, blen): fused unequal-length kernel —
  # combine over the shorter operand then propagate carry/borrow across the
  # longer one's remainder, in a single pass. `a` MUST be the longer operand
  # (alen >= blen); the caller orders them. Returns carry/borrow out.
  if name in ("asm_add_uneq" "asm_sub_uneq") && receiver == nil && args != nil && args.size() == 5
    uo = asm_ptr_operand(ctx, args[0])
    ua = asm_ptr_operand(ctx, args[1])
    ualen = lower_machine_int_expression(ctx, args[2], :i64)
    ub = asm_ptr_operand(ctx, args[3])
    ublen = lower_machine_int_expression(ctx, args[4], :i64)
    ut = next_temp(wfn)
    if name == "asm_add_uneq"
      emit_wire_asm_add_uneq(wfn, ua, ub, current_block(wfn)[:label], ualen, ublen, uo, ut)
    else
      emit_wire_asm_sub_uneq(wfn, ua, ub, current_block(wfn)[:label], ualen, ublen, uo, ut)
    return typed_value(:raw_i64, ut)

  # asm_sub_no(out, oo, a, ao, b, bo, n): offset sub_n; sbcs loop; returns borrow.
  # Pointer operands accept typed arrays AND raw machine-int addresses,
  # exactly like asm_add_no above.
  if name == "asm_sub_no" && receiver == nil && args != nil && args.size() == 7
    oor = lower_machine_int_expression(ctx, args[1], :i64)
    aor = lower_machine_int_expression(ctx, args[3], :i64)
    bor = lower_machine_int_expression(ctx, args[5], :i64)
    nraw = lower_machine_int_expression(ctx, args[6], :i64)
    to = asm_ptr_operand(ctx, args[0])
    ta = asm_ptr_operand(ctx, args[2])
    tb = asm_ptr_operand(ctx, args[4])
    tc = next_temp(wfn)
    emit_wire_asm_sub_no(wfn, aor, ta, bor, tb, nraw, oor, to, tc)
    return typed_value(:raw_i64, tc)

  # asm_addmul1(out, oo, a, ao, bsc, n): offset addmul_1;
  # out[oo..] += a[ao..]*bsc; returns carry-out. The dominant Toom basecase loop.
  if name == "asm_addmul1" && receiver == nil && args != nil && args.size() == 6
    ov = lower_expression(ctx, args[0])
    oor = lower_machine_int_expression(ctx, args[1], :i64)
    av = lower_expression(ctx, args[2])
    aor = lower_machine_int_expression(ctx, args[3], :i64)
    bsc = lower_machine_int_expression(ctx, args[4], :u64)
    nraw = lower_machine_int_expression(ctx, args[5], :i64)
    to = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, ov[:value], to)
    ta = next_temp(wfn)
    emit_wire_arr_data_ptr(wfn, av[:value], ta)
    tc = next_temp(wfn)
    emit_wire_asm_addmul1(wfn, aor, ta, bsc, nraw, oor, to, tc)
    return typed_value(:raw_i64, tc)

  # asm_mulbase(out, oo, a, ao, b, bo, na, nb): schoolbook multiplication in one asm
  # block; out[oo..oo+na+nb) = a[ao..]*b[bo..]. One call/basecase. Returns 0.
  if name == "asm_mulbase" && receiver == nil && args != nil && args.size() == 8
    oor = lower_machine_int_expression(ctx, args[1], :i64)
    aor = lower_machine_int_expression(ctx, args[3], :i64)
    bor = lower_machine_int_expression(ctx, args[5], :i64)
    nar = lower_machine_int_expression(ctx, args[6], :i64)
    nbr = lower_machine_int_expression(ctx, args[7], :i64)
    to = asm_ptr_operand(ctx, args[0])
    ta = asm_ptr_operand(ctx, args[2])
    tb = asm_ptr_operand(ctx, args[4])
    tc = next_temp(wfn)
    emit_wire_asm_mulbase(wfn, aor, ta, bor, tb, nar, nbr, oor, to, tc)
    return typed_value(:raw_i64, tc)

  # Lazy pipeline: `source.lazy/sq/cube.take(n)`. `.take(n)` on a
  # fused-pipeline receiver (:map / :calc) routes to a take-bounded
  # variant of lower_pipeline that exits after n produced elements —
  # one loop, no source materialization. `.lazy` is a passthrough
  # marker; fuse_pipeline unwraps `Call(_, "lazy", [])` at the base.
  if name == "take" && args != nil && args.size() == 1 && is_ast_node?(receiver) && ast_kind(receiver) in (:map :calc)
    materialize_bindings(ctx)
    return lower_pipeline(ctx, receiver, args[0])
  if name == "lazy" && (args == nil || args.size() == 0) && receiver != nil
    return lower_expression(ctx, receiver)

  # Explicit fused multiply-add: `fma(a, b, c)` over floats lowers to
  # llvm.fma.f64 — a GUARANTEED single-rounding fuse on every target (soft-float
  # fallback where no hardware FMA exists), like C's fma() from <math.h>. This
  # is the ONLY way to get an FMA in strict math mode, and it fuses in every
  # mode. Gated on all three args being statically float so a user-defined
  # `fma` over other types still dispatches normally. Operands ride on
  # lhs/rhs/value (apply_subst / content_hash already rewrite those — see the
  # :fmuladd_f64 emitter case).
  if receiver == nil && name == "fma" && args != nil && args.size() == 3
    fa0 = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    fa1 = infer_type(args[1], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    fa2 = infer_type(args[2], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    if fa0 in (:float :f64) && fa1 in (:float :f64) && fa2 in (:float :f64)
      fma_a = ensure_raw_f64(wfn, lower_expression(ctx, args[0]))
      fma_b = ensure_raw_f64(wfn, lower_expression(ctx, args[1]))
      fma_c = ensure_raw_f64(wfn, lower_expression(ctx, args[2]))
      fma_t = next_temp(wfn)
      emit_wire_fma_f64(wfn, fma_a, fma_b, fma_t, fma_c)
      return typed_value(:raw_f64, fma_t)

  # Rewrite `$bytes[i]` / `$bits[i]` (and any
  # `$<view>[i]`) into a :view_access AST node. The lexer emits the
  # `$<name>` as a :GLOBAL token which the parser turns into a :gvar
  # node (older parsers used :var), so the index call lands here as
  # `:call recv=:gvar "$bytes",
  # name="[]"`. Routing through lower_view_access produces the
  # view_load_byte / view_load_bit ops with proper !range metadata.
  if receiver != nil && name in ("\[]" "[]") && args.size() == 1 && (ast_kind(receiver) == :var || ast_kind(receiver) == :gvar) && receiver.name != nil && receiver.name.starts_with?("$") && ctx[:class_name] != nil
    bare = receiver.name.slice(1, receiver.name.size() - 1)
    finfo = view_field_info(ctx, bare)
    # Fixed inline arrays live at field_offset + index inside the receiver's
    # backing struct. The containing method performs its own semantic bounds
    # check; this lowering is deliberately a bounds-independent raw u8 load.
    if finfo != nil && inline_u8_array_field?(finfo[:type])
      self_tv = lower_var(ctx, Tungsten:AST:Var.new("__self"))
      self_reg = ensure_i64_value(wfn, self_tv)
      idx_tv = lower_expression(ctx, args[0])
      idx_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
      effective_offset = finfo[:offset]
      if class_uses_implicit_type_byte?(ctx[:class_name])
        effective_offset += 1
      temp = next_temp(wfn)
      emit_wire_view_load_inline_byte(wfn, idx_raw, effective_offset, self_reg, temp)
      if raw_view_class?(ctx[:mod], ctx[:class_name])
        wire_set(last_emitted_instruction(wfn), :raw_ptr, true)
      return typed_value(:raw_int, temp)
    # Widened inline elements (u16..u64 and bare `T[]` tails, e.g. BigInt's
    # `u64[] limbs`): strided raw load at field_offset + index * elem_size.
    if finfo != nil && inline_array_field?(finfo[:type])
      self_tv = lower_var(ctx, Tungsten:AST:Var.new("__self"))
      self_reg = ensure_i64_value(wfn, self_tv)
      idx_tv = lower_expression(ctx, args[0])
      idx_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
      effective_offset = finfo[:offset]
      if class_uses_implicit_type_byte?(ctx[:class_name])
        effective_offset += 1
      elem = inline_array_element_type(finfo[:type])
      temp = next_temp(wfn)
      emit_wire_view_load_inline_elem(wfn, elem, idx_raw, effective_offset, self_reg, type_size(elem), temp)
      if raw_view_class?(ctx[:mod], ctx[:class_name])
        wire_set(last_emitted_instruction(wfn), :raw_ptr, true)
      return typed_value(view_field_value_type(elem), temp)
    # Unknown `$view[i]` names retain the older raw-object-relative behavior.
    if finfo == nil
      return lower_view_access(ctx, Tungsten:AST:ViewAccess.new(bare, args[0]))

  # Store twin of the gvar-shaped element load above.
  if receiver != nil && name in ("\[]=" "[]=") && args.size() == 2 && (ast_kind(receiver) == :var || ast_kind(receiver) == :gvar) && receiver.name != nil && receiver.name.starts_with?("$") && ctx[:class_name] != nil
    bare = receiver.name.slice(1, receiver.name.size() - 1)
    finfo = view_field_info(ctx, bare)
    if finfo != nil && inline_array_field?(finfo[:type])
      self_tv = lower_var(ctx, Tungsten:AST:Var.new("__self"))
      self_reg = ensure_i64_value(wfn, self_tv)
      idx_tv = lower_expression(ctx, args[0])
      idx_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
      elem = inline_array_element_type(finfo[:type])
      val_tv = lower_expression(ctx, args[1])
      val_type = infer_type(args[1], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      val_raw = ensure_raw_machine_int(wfn, val_tv, elem == "u64" ? :u64 : :i64, val_type)
      effective_offset = finfo[:offset]
      if class_uses_implicit_type_byte?(ctx[:class_name])
        effective_offset += 1
      temp = next_temp(wfn)
      emit_wire_view_store_inline_elem(wfn, elem, idx_raw, effective_offset, self_reg, type_size(elem), temp, val_raw)
      if raw_view_class?(ctx[:mod], ctx[:class_name])
        wire_set(last_emitted_instruction(wfn), :raw_ptr, true)
      return typed_value(view_field_value_type(elem), temp)

  # `$<view>.<field>` — explicit access to a named
  # view's field. With one data block per class, `$data.tag` is
  # equivalent to bare `$tag`. Route to lower_view_field so the field
  # lookup goes through the same view_layouts table.
  if receiver != nil && (ast_kind(receiver) == :var || ast_kind(receiver) == :gvar) && receiver.name != nil && receiver.name.starts_with?("$") && ctx[:class_name] != nil && (args == nil || args.size() == 0)
    bare_recv = receiver.name.slice(1, receiver.name.size() - 1)
    field_info = view_field_info(ctx, name)
    # Only fire when the field resolves AND the receiver is a view-block
    # name (e.g. "data") — i.e. the receiver name is NOT itself a field.
    if field_info != nil && view_field_info(ctx, bare_recv) == nil
      return lower_view_field(ctx, Tungsten:AST:ViewField.new(name))

  if receiver != nil && name in ("\[]" "[]") && args.size() == 1 && ast_kind(receiver) == :view_field
    info = view_field_info(ctx, receiver.field)
    if info != nil && inline_u8_array_field?(info[:type])
      self_tv = lower_var(ctx, Tungsten:AST:Var.new("__self"))
      self_reg = ensure_i64_value(wfn, self_tv)
      idx_tv = lower_expression(ctx, args[0])
      idx_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
      effective_offset = info[:offset]
      if class_uses_implicit_type_byte?(ctx[:class_name])
        effective_offset += 1
      temp = next_temp(wfn)
      emit_wire_view_load_inline_byte(wfn, idx_raw, effective_offset, self_reg, temp)
      if raw_view_class?(ctx[:mod], ctx[:class_name])
        wire_set(last_emitted_instruction(wfn), :raw_ptr, true)
      return typed_value(:raw_int, temp)
    # Widened inline elements (u16..u64 and bare `T[]` tails): strided raw
    # load; the containing method owns the semantic bounds check.
    if info != nil && inline_array_field?(info[:type])
      self_tv = lower_var(ctx, Tungsten:AST:Var.new("__self"))
      self_reg = ensure_i64_value(wfn, self_tv)
      idx_tv = lower_expression(ctx, args[0])
      idx_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
      effective_offset = info[:offset]
      if class_uses_implicit_type_byte?(ctx[:class_name])
        effective_offset += 1
      elem = inline_array_element_type(info[:type])
      temp = next_temp(wfn)
      emit_wire_view_load_inline_elem(wfn, elem, idx_raw, effective_offset, self_reg, type_size(elem), temp)
      if raw_view_class?(ctx[:mod], ctx[:class_name])
        wire_set(last_emitted_instruction(wfn), :raw_ptr, true)
      return typed_value(view_field_value_type(elem), temp)
    if info != nil && pointer_array_field?(info[:type])
      ptr_tv = lower_view_field(ctx, receiver)
      idx_tv = lower_expression(ctx, args[0])
      idx_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
      temp = next_temp(wfn)
      elem_type = pointer_array_element_type(info[:type])
      emit_wire_ptr_slot_get(wfn, idx_raw, ptr_tv[:value], elem_type, temp)
      if elem_type == "w64"
        return typed_value(:i64, temp)
      return typed_value(:raw_int, temp)

  # `$limbs[i] = v` — inline array element store, the truncate-and-store twin
  # of the strided load. Bounds-independent raw memory like the loads; the
  # containing method owns the semantic check and any shared/alias contract
  # (for BigInt limbs that is the WBigint.shared discipline).
  if receiver != nil && name in ("\[]=" "[]=") && args.size() == 2 && ast_kind(receiver) == :view_field && ctx[:class_name] != nil
    info = view_field_info(ctx, receiver.field)
    if info != nil && inline_array_field?(info[:type])
      self_tv = lower_var(ctx, Tungsten:AST:Var.new("__self"))
      self_reg = ensure_i64_value(wfn, self_tv)
      idx_tv = lower_expression(ctx, args[0])
      idx_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
      elem = inline_array_element_type(info[:type])
      val_tv = lower_expression(ctx, args[1])
      val_type = infer_type(args[1], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      val_raw = ensure_raw_machine_int(wfn, val_tv, elem == "u64" ? :u64 : :i64, val_type)
      effective_offset = info[:offset]
      if class_uses_implicit_type_byte?(ctx[:class_name])
        effective_offset += 1
      temp = next_temp(wfn)
      emit_wire_view_store_inline_elem(wfn, elem, idx_raw, effective_offset, self_reg, type_size(elem), temp, val_raw)
      if raw_view_class?(ctx[:mod], ctx[:class_name])
        wire_set(last_emitted_instruction(wfn), :raw_ptr, true)
      return typed_value(view_field_value_type(elem), temp)

  # `value$bytes[i]` — explicit-receiver fixed inline field access. A named
  # type hint on `value` selects the backing layout; the source method is
  # responsible for checking the dynamic type before applying that hint.
  if receiver != nil && name in ("\[]" "[]") && args.size() == 1 && ast_kind(receiver) == :view_field_var
    recv_node = receiver.receiver
    recv_type = infer_type(recv_node, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    layout_class = view_layout_class_for_type(ctx[:mod], recv_type)
    if layout_class != nil
      info = ctx[:mod][:view_layouts][layout_class][receiver.field]
      if info != nil && inline_u8_array_field?(info[:type])
        recv_tv = lower_expression(ctx, recv_node)
        recv_reg = ensure_i64_value(wfn, recv_tv)
        idx_tv = lower_expression(ctx, args[0])
        idx_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
        idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
        effective_offset = info[:offset]
        if class_uses_implicit_type_byte?(layout_class)
          effective_offset += 1
        temp = next_temp(wfn)
        emit_wire_view_load_inline_byte(wfn, idx_raw, effective_offset, recv_reg, temp)
        if raw_view_class?(ctx[:mod], layout_class)
          wire_set(last_emitted_instruction(wfn), :raw_ptr, true)
        return typed_value(:raw_int, temp)
      # Widened inline elements on an explicit receiver (`other$limbs[i]`):
      # binary numeric methods read the second operand's limbs this way.
      if info != nil && inline_array_field?(info[:type])
        recv_tv = lower_expression(ctx, recv_node)
        recv_reg = ensure_i64_value(wfn, recv_tv)
        idx_tv = lower_expression(ctx, args[0])
        idx_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
        idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
        effective_offset = info[:offset]
        if class_uses_implicit_type_byte?(layout_class)
          effective_offset += 1
        elem = inline_array_element_type(info[:type])
        temp = next_temp(wfn)
        emit_wire_view_load_inline_elem(wfn, elem, idx_raw, effective_offset, recv_reg, type_size(elem), temp)
        if raw_view_class?(ctx[:mod], layout_class)
          wire_set(last_emitted_instruction(wfn), :raw_ptr, true)
        return typed_value(view_field_value_type(elem), temp)

  # Store twin of the explicit-receiver element load (`result$limbs[i] = v`):
  # kernel methods write a fresh result object's limbs this way.
  if receiver != nil && name in ("\[]=" "[]=") && args.size() == 2 && ast_kind(receiver) == :view_field_var
    recv_node = receiver.receiver
    recv_type = infer_type(recv_node, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    layout_class = view_layout_class_for_type(ctx[:mod], recv_type)
    if layout_class != nil
      info = ctx[:mod][:view_layouts][layout_class][receiver.field]
      if info != nil && inline_array_field?(info[:type])
        recv_tv = lower_expression(ctx, recv_node)
        recv_reg = ensure_i64_value(wfn, recv_tv)
        idx_tv = lower_expression(ctx, args[0])
        idx_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
        idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
        elem = inline_array_element_type(info[:type])
        val_tv = lower_expression(ctx, args[1])
        val_type = infer_type(args[1], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
        val_raw = ensure_raw_machine_int(wfn, val_tv, elem == "u64" ? :u64 : :i64, val_type)
        effective_offset = info[:offset]
        if class_uses_implicit_type_byte?(layout_class)
          effective_offset += 1
        temp = next_temp(wfn)
        emit_wire_view_store_inline_elem(wfn, elem, idx_raw, effective_offset, recv_reg, type_size(elem), temp, val_raw)
        if raw_view_class?(ctx[:mod], layout_class)
          wire_set(last_emitted_instruction(wfn), :raw_ptr, true)
        return typed_value(view_field_value_type(elem), temp)

  # Fast `node.field` access: when the receiver's static type is a
  # specific AST kind AND `name` is a slab field on that kind AND
  # there are no args/block, rewrite to a direct ast_get call —
  # skipping the per-kind method dispatch + accessor frame. Routed
  # through ast_get (not an inline w_node_field_load) so the offset
  # is resolved from the RUNTIME kind: sound even if infer_type's
  # static guess is wrong (a reassigned local). The strict gate
  # (specific AST kind, not :i64) avoids method-name collisions and
  # keeps the rewrite scoped to provable AST nodes; untyped
  # receivers fall through to per-kind dispatch, which resolves the
  # materialized accessor on the kind's class (→ Node via the
  # superclass chain) — also sound.
  if receiver != nil && (args == nil || args.size() == 0) && node.block == nil
    recv_type = infer_type(receiver, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    if recv_type != nil && kind_id_table[recv_type] != nil
      if slab_offset_for(recv_type, name.to_sym()) != nil
        synthetic = Tungsten:AST:Call.new(nil, "ast_get", [receiver, Tungsten:AST:Symbol.new(name)], nil)
        return lower_call(ctx, synthetic)

  # Receiver calls → dynamic dispatch
  if receiver != nil
    return lower_method_call(ctx, node)

  # Built-in class constructors: StringBuffer() / StringBuffer(N) → w_strbuf_new(N)
  if name == "StringBuffer"
    if args.size() > 0
      cap_val = lower_expression(ctx, args[0])
    else
      cap_val = typed_value(:raw_int, "0")
    cap_reg = ensure_i64_value(wfn, cap_val)
    # ## reuse — per-site thread-local slot reused across calls. Capacity
    # grows on demand; length resets to 0 on each hit.
    if node.reuse_safe == true
      cap_raw = next_temp(wfn)
      emit_wire_nanunbox_int(wfn, cap_reg, cap_raw, cap_raw + ".shl")
      site_id = ctx[:mod][:next_reuse_site]
      ctx[:mod][:next_reuse_site] = site_id + 1
      slot_name = "reuse.site." + site_id.to_s()
      ctx[:mod][:reuse_sites].push(slot_name)
      temp = next_temp(wfn)
      emit_wire_call_reuse_or_new_strbuf(wfn, cap_raw, slot_name, temp)
      return typed_value(:i64, temp)
    # ## recycle — pop from pool or allocate; recycled at scope exit.
    if node.recycle_safe == true
      cap_raw = next_temp(wfn)
      emit_wire_nanunbox_int(wfn, cap_reg, cap_raw, cap_raw + ".shl")
      temp = next_temp(wfn)
      emit_wire_call_recycle_or_new_strbuf(wfn, cap_raw, temp)
      track_recycle_temp(wfn, temp, :strbuf, recycle_scope_needs_cleanup?(ctx, wfn))
      return typed_value(:i64, temp)
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, nil, [cap_reg], nil, nil, "w_strbuf_new", nil, nil, temp)
    return typed_value(:i64, temp)

  # raw_load_u8(ptr, offset) → inline LLVM byte load from a raw pointer.
  # Intended for tight parsers that already hoisted a stable byte pointer
  # from a runtime value via ccall_nobox.
  if name == "raw_load_u8" && args.size() == 2
    ptr_tv = lower_expression(ctx, args[0])
    idx_tv = lower_expression(ctx, args[1])
    ptr_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    idx_type = infer_type(args[1], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    ptr_raw = ensure_raw_machine_int(wfn, ptr_tv, :i64, ptr_type)
    idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
    temp = next_temp(wfn)
    emit_wire_load_u8_ptr(wfn, idx_raw, ptr_raw, temp)
    return typed_value(:raw_int, temp)

  # raw_store_u8(ptr, offset, value) → inline LLVM byte store to a raw
  # pointer. Pointer/index/value are all machine integers; the returned value
  # is the truncated byte. Byte codecs use this after hoisting a stable,
  # start-adjusted data pointer from their preallocated u8[] output.
  if name == "raw_store_u8" && args.size() == 3
    ptr_tv = lower_expression(ctx, args[0])
    idx_tv = lower_expression(ctx, args[1])
    value_tv = lower_expression(ctx, args[2])
    ptr_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    idx_type = infer_type(args[1], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    value_type = infer_type(args[2], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    ptr_raw = ensure_raw_machine_int(wfn, ptr_tv, :i64, ptr_type)
    idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
    value_raw = ensure_raw_machine_int(wfn, value_tv, :i64, value_type)
    temp = next_temp(wfn)
    emit_wire_store_u8_ptr(wfn, idx_raw, ptr_raw, temp, value_raw)
    return typed_value(:raw_int, temp)

  # raw_load_u32(ptr, offset) → inline unaligned little-endian u32 load from
  # a raw byte pointer. Use for fixed ASCII sentinels such as CRLFCRLF.
  if name == "raw_load_u32" && args.size() == 2
    ptr_tv = lower_expression(ctx, args[0])
    idx_tv = lower_expression(ctx, args[1])
    ptr_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    idx_type = infer_type(args[1], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    ptr_raw = ensure_raw_machine_int(wfn, ptr_tv, :i64, ptr_type)
    idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
    temp = next_temp(wfn)
    emit_wire_load_u32_ptr(wfn, idx_raw, ptr_raw, temp)
    return typed_value(:raw_int, temp)

  # raw_load_u64(ptr, offset) → inline unaligned u64 load from a raw byte
  # pointer. Intended for hot ASCII header/tag comparisons.
  if name == "raw_load_u64" && args.size() == 2
    ptr_tv = lower_expression(ctx, args[0])
    idx_tv = lower_expression(ctx, args[1])
    ptr_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    idx_type = infer_type(args[1], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    ptr_raw = ensure_raw_machine_int(wfn, ptr_tv, :i64, ptr_type)
    idx_raw = ensure_raw_machine_int(wfn, idx_tv, :i64, idx_type)
    temp = next_temp(wfn)
    emit_wire_load_u64_ptr(wfn, idx_raw, ptr_raw, temp)
    return typed_value(:raw_i64, temp)

  # raw_load_u8(ptr [, offset]) / raw_store_u8(ptr, [offset,] value) /
  # raw_load_u32(ptr [, offset]) / raw_load_u64(ptr [, offset])
  if name == "raw_load_u8" && args.size() == 1 && node.block == nil
    ptr_tv = lower_expression(ctx, args[0])
    ptr_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    ptr_raw = ensure_raw_machine_int(wfn, ptr_tv, :i64, ptr_type)
    temp = next_temp(wfn)
    emit_wire_load_u8_ptr(wfn, "0", ptr_raw, temp)
    return typed_value(:raw_int, temp)

  if name == "raw_store_u8" && args.size() == 2 && node.block == nil
    ptr_tv = lower_expression(ctx, args[0])
    value_tv = lower_expression(ctx, args[1])
    ptr_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    value_type = infer_type(args[1], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    ptr_raw = ensure_raw_machine_int(wfn, ptr_tv, :i64, ptr_type)
    value_raw = ensure_raw_machine_int(wfn, value_tv, :i64, value_type)
    temp = next_temp(wfn)
    emit_wire_store_u8_ptr(wfn, "0", ptr_raw, temp, value_raw)
    return typed_value(:raw_int, temp)

  if name == "raw_load_u32" && args.size() == 1 && node.block == nil
    ptr_tv = lower_expression(ctx, args[0])
    ptr_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    ptr_raw = ensure_raw_machine_int(wfn, ptr_tv, :i64, ptr_type)
    temp = next_temp(wfn)
    emit_wire_load_u32_ptr(wfn, "0", ptr_raw, temp)
    return typed_value(:raw_int, temp)

  if name == "raw_load_u64" && args.size() == 1 && node.block == nil
    ptr_tv = lower_expression(ctx, args[0])
    ptr_type = infer_type(args[0], ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    ptr_raw = ensure_raw_machine_int(wfn, ptr_tv, :i64, ptr_type)
    temp = next_temp(wfn)
    emit_wire_load_u64_ptr(wfn, "0", ptr_raw, temp)
    return typed_value(:raw_i64, temp)

  # Systems raw memory, aligned pointer, heap-allocator, atomic, float-bitcast,
  # and endian intrinsics: lower operands as raw machine scalars and invoke
  # private alwaysinline LLVM IR helpers, emitting zero C wrappers and zero boxing.
  if name in ("raw_load_i8" "raw_load_u16" "raw_load_i16" "raw_load_i32" "ptr_load_u16" "ptr_load_u32" "ptr_load_u64") && (args.size() == 1 || args.size() == 2) && node.block == nil
    a0 = lower_machine_int_expression(ctx, args[0], :i64)
    a1 = args.size() == 2 ? lower_machine_int_expression(ctx, args[1], :i64) : "0"
    helper = "__w_" + name
    ctx[:mod][:ccall_fns][helper] = 2
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, ["i64", "i64"], [a0, a1], nil, nil, helper, nil, nil, temp)
    return typed_value(:raw_i64, temp)

  if name in ("raw_load_f32" "raw_load_f64") && (args.size() == 1 || args.size() == 2) && node.block == nil
    a0 = lower_machine_int_expression(ctx, args[0], :i64)
    a1 = args.size() == 2 ? lower_machine_int_expression(ctx, args[1], :i64) : "0"
    helper = "__w_" + name
    ctx[:mod][:ccall_fns][helper] = 2
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, ["i64", "i64"], [a0, a1], nil, nil, helper, nil, nil, temp)
    is_f32 = name == "raw_load_f32"
    wire_set(last_emitted_instruction(wfn), :ret_llvm_type, is_f32 ? "float" : "double")
    return typed_value(is_f32 ? :raw_f32 : :raw_f64, temp)

  if name in ("raw_store_u16" "raw_store_u32" "raw_store_u64" "ptr_store_u16" "ptr_store_u32" "ptr_store_u64") && (args.size() == 2 || args.size() == 3) && node.block == nil
    a0 = lower_machine_int_expression(ctx, args[0], :i64)
    a1 = args.size() == 3 ? lower_machine_int_expression(ctx, args[1], :i64) : "0"
    a2 = lower_machine_int_expression(ctx, args[args.size() - 1], :u64)
    helper = "__w_" + name
    ctx[:mod][:ccall_fns][helper] = 3
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, ["i64", "i64", "i64"], [a0, a1, a2], nil, nil, helper, nil, nil, temp)
    return typed_value(:raw_i64, temp)

  if name in ("raw_store_f32" "raw_store_f64") && (args.size() == 2 || args.size() == 3) && node.block == nil
    a0 = lower_machine_int_expression(ctx, args[0], :i64)
    a1 = args.size() == 3 ? lower_machine_int_expression(ctx, args[1], :i64) : "0"
    vtv = lower_expression(ctx, args[args.size() - 1])
    is_f32 = name == "raw_store_f32"
    a2 = is_f32 ? ensure_raw_f32(wfn, vtv) : ensure_raw_f64(wfn, vtv)
    fty = is_f32 ? "float" : "double"
    helper = "__w_" + name
    ctx[:mod][:ccall_fns][helper] = 3
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, ["i64", "i64", fty], [a0, a1, a2], nil, nil, helper, nil, nil, temp)
    wire_set(last_emitted_instruction(wfn), :ret_llvm_type, fty)
    return typed_value(is_f32 ? :raw_f32 : :raw_f64, temp)

  if name == "stack_alloc" && args.size() == 1 && node.block == nil && is_ast_node?(args[0]) && ast_kind(args[0]) == :int && args[0].value > 0
    nbytes = ((args[0].value + 7) >> 3) << 3
    slot_ptr = ensure_var_slot(wfn, "__sa_" + wfn[:next_var].to_s(), "\[" + nbytes.to_s() + " x i8]")
    temp = next_temp(wfn)
    emit_wire_ptr_to_i64(wfn, temp, slot_ptr)
    return typed_value(:raw_i64, temp)

  if name in ("raw_malloc" "raw_free" "raw_atomic_load_u32" "raw_atomic_load_u64") && args.size() == 1 && node.block == nil
    a0 = lower_machine_int_expression(ctx, args[0], :i64)
    helper = "__w_" + name
    ctx[:mod][:ccall_fns][helper] = 1
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, ["i64"], [a0], nil, nil, helper, nil, nil, temp)
    return typed_value(:raw_i64, temp)

  if name in ("bswap16" "bswap32" "bswap64") && args.size() == 1 && node.block == nil
    a0 = lower_machine_int_expression(ctx, args[0], :u64)
    helper = name == "bswap16" ? "__w_bit_bswap_u16" : (name == "bswap32" ? "__w_bit_bswap_u32" : "__w_bit_bswap_u64")
    ctx[:mod][:ccall_fns][helper] = 1
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, ["i64"], [a0], nil, nil, helper, nil, nil, temp)
    return typed_value(:raw_i64, temp)

  if name in ("raw_calloc" "raw_realloc" "raw_atomic_store_u32" "raw_atomic_store_u64" "raw_atomic_fetch_add_u64") && args.size() == 2 && node.block == nil
    a0 = lower_machine_int_expression(ctx, args[0], :i64)
    a1 = lower_machine_int_expression(ctx, args[1], :i64)
    helper = "__w_" + name
    ctx[:mod][:ccall_fns][helper] = 2
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, ["i64", "i64"], [a0, a1], nil, nil, helper, nil, nil, temp)
    return typed_value(:raw_i64, temp)

  if name in ("raw_memcpy" "raw_memmove" "raw_memset" "raw_memcmp" "raw_atomic_cas_u64") && args.size() == 3 && node.block == nil
    a0 = lower_machine_int_expression(ctx, args[0], :i64)
    a1 = lower_machine_int_expression(ctx, args[1], :i64)
    a2 = lower_machine_int_expression(ctx, args[2], :i64)
    helper = "__w_" + name
    ctx[:mod][:ccall_fns][helper] = 3
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, ["i64", "i64", "i64"], [a0, a1, a2], nil, nil, helper, nil, nil, temp)
    return typed_value(:raw_i64, temp)

  if name == "raw_f64_to_bits" && args.size() == 1 && node.block == nil
    raw64 = ensure_raw_f64(wfn, lower_expression(ctx, args[0]))
    temp = next_temp(wfn)
    emit_wire_bitcast_f64_i64(wfn, temp, raw64)
    return typed_value(:raw_i64, temp)

  if name == "raw_bits_to_f64" && args.size() == 1 && node.block == nil
    b = lower_machine_int_expression(ctx, args[0], :u64)
    temp = next_temp(wfn)
    emit_wire_bitcast_i64_f64(wfn, temp, b)
    return typed_value(:raw_f64, temp)

  if name == "raw_f32_to_bits" && args.size() == 1 && node.block == nil
    raw32 = ensure_raw_f32(wfn, lower_expression(ctx, args[0]))
    bits32 = next_temp(wfn)
    temp = next_temp(wfn)
    emit_wire_bitcast_f32_i32(wfn, bits32, raw32)
    emit_wire_zext_i32_i64(wfn, temp, bits32)
    return typed_value(:raw_i64, temp)

  if name == "raw_bits_to_f32" && args.size() == 1 && node.block == nil
    b = lower_machine_int_expression(ctx, args[0], :u64)
    bits32 = next_temp(wfn)
    temp = next_temp(wfn)
    emit_wire_trunc_i64_i32(wfn, bits32, b)
    emit_wire_bitcast_i32_f32(wfn, temp, bits32)
    return typed_value(:raw_f32, temp)

  # l1d_cache_bytes() / l2_cache_bytes() / cpus_per_l2() fold to literals in a
  # native build (host_cache_bytes); a cross build keeps the runtime sysctl.
  if name in ("l1d_cache_bytes" "l2_cache_bytes" "cpus_per_l2") && (args == nil || args.size() == 0) && host_native_build?()
    return lower_expression(ctx, Tungsten:AST:Int.new(host_cache_bytes(ctx[:mod], name)))

  # popcount(x) → llvm.ctpop.i64 (CNT+ADDV on arm64, POPCNT on x86). A
  # byte-table `pop[b]` costs two dependent loads per byte; this is one
  # instruction per 8 bytes. Returns :raw_i64.
  if name == "popcount" && args.size() == 1
    a_raw = lower_machine_int_expression(ctx, args[0], :u64)
    t = next_temp(wfn)
    emit_wire_ctpop_i64(wfn, t, a_raw)
    return typed_value(:raw_i64, t)

  # cttz(x) → llvm.cttz.i64 (RBIT+CLZ on arm64, TZCNT on x86): the index of
  # the lowest set bit, 64 for x == 0. Enumerating the set bits of a word is
  # `while w != 0 … t = cttz(w) … w = w & (w - 1)`, one step per bit instead
  # of a test per bit — how the prime-list writer walks a sieve word.
  # Returns :raw_i64.
  if name == "cttz" && args.size() == 1
    a_raw = lower_machine_int_expression(ctx, args[0], :u64)
    t = next_temp(wfn)
    emit_wire_cttz_i64(wfn, t, a_raw)
    return typed_value(:raw_i64, t)

  # clz(x) / clz32(x): leading zero bits of the 64-bit / low 32-bit word
  # (64 / 32 for zero); ctz(x) / ctz32(x): trailing zero bits; popcount32(x):
  # set bits of the low 32-bit word. One instruction each (llvm.ctlz/cttz/
  # ctpop through the BitOps helpers), raw i64 result.
  if name in ("clz" "clz32" "ctz" "ctz32" "popcount32") && args.size() == 1 && node.block == nil
    helper = "__w_bit_ctlz_u64"
    width = :u64
    if name == "clz32"
      helper = "__w_bit_ctlz_u32"
      width = :u32
    elsif name == "ctz"
      helper = "__w_bit_cttz_u64"
    elsif name == "ctz32"
      helper = "__w_bit_cttz_u32"
      width = :u32
    elsif name == "popcount32"
      helper = "__w_bit_ctpop_u32"
      width = :u32
    if width == :u32
      arg = Tungsten:AST:TypeAscription.new(Tungsten:AST:BinaryOp.new(args[0], :AMPERSAND, Tungsten:AST:Int.new(4294967295)), "u32")
    else
      arg = Tungsten:AST:TypeAscription.new(args[0], "u64")
    return lower_call(ctx, Tungsten:AST:Call.new(nil, "ccall_nobox", [Tungsten:AST:String.new(helper), arg], nil))

  # array_load_u64(u8arr, byte_off) → the unaligned little-endian i64 word at
  # byte_off of a u8[] payload; array_store_u64(u8arr, byte_off, v) stores
  # one. Eight bytes per access instead of eight subscripts — the sieve
  # counts 8 bytes per popcount and writes presieve patterns a word at a
  # time. No bounds check: callers own the arithmetic, exactly as with
  # raw_load_u64. Both return :raw_i64 (the store returns v).
  if name == "array_load_u64" && args.size() == 2
    arr_reg = ensure_i64_value(wfn, lower_expression(ctx, args[0]))
    off_raw = lower_machine_int_expression(ctx, args[1], :i64)
    t = next_temp(wfn)
    emit_wire_typed_array_load_u64(wfn, arr_reg, off_raw, t)
    stamp_alias_scope(ctx, wfn, args[0])
    return typed_value(:raw_i64, t)
  if name == "array_store_u64" && args.size() == 3
    arr_reg = ensure_i64_value(wfn, lower_expression(ctx, args[0]))
    off_raw = lower_machine_int_expression(ctx, args[1], :i64)
    v_raw = lower_machine_int_expression(ctx, args[2], :u64)
    t = next_temp(wfn)
    emit_frozen_check(ctx, arr_reg, args[0], node)
    emit_wire_typed_array_store_u64(wfn, arr_reg, off_raw, t, v_raw)
    stamp_alias_scope(ctx, wfn, args[0])
    return typed_value(:raw_i64, t)

  # prefetch(arr, byte_off) → llvm.prefetch of the payload byte at byte_off
  # (read, high locality, data cache). PRFM never faults, so no bounds
  # check — a miss just wastes a slot. For hiding L2/DRAM latency across
  # iterations of pointer-chasing loops. Returns 0.
  if name == "prefetch" && args.size() == 2
    arr_reg = ensure_i64_value(wfn, lower_expression(ctx, args[0]))
    off_raw = lower_machine_int_expression(ctx, args[1], :i64)
    t = next_temp(wfn)
    emit_wire_typed_array_prefetch(wfn, arr_reg, off_raw, t)
    stamp_alias_scope(ctx, wfn, args[0])
    return typed_value(:raw_i64, t)

  # slab_alloc_init(kind, sc, field0, field1, ...) — slab-AST node
  # constructor intrinsic. Replaces the three-step:
  #   n = ccall_nobox("w_node_alloc", KIND, SC)
  #   ccall_nobox("w_node_field_store", n, 0, field0)
  #   ccall_nobox("w_node_field_store", n, 1, field1)
  #   n
  # with a single fused emit op that bumps the arena once and writes
  # all field values against the just-computed slot address. Saves
  # N-1 redundant slot-address derivations per constructor (the
  # standalone field_store path re-extracts cursor/sc/stride/base
  # from the W_PACKED_NODE on every call, ~10 LLVM ops apiece).
  #
  # First two args (kind, sc) must lower to literal i64 values; the
  # rest are arbitrary expressions stored at slots 0..N-1.
  if name == "slab_alloc_init" && args.size() >= 2
    # Kind and sc must be raw i64 — they're indices/payload bits, not
    # NaN-boxed WValues. Same convention as ccall_nobox: if the lowered
    # expression already produced a raw machine int (e.g. from a `## i64`
    # global), use it directly; otherwise box-then-treat-as-i64.
    kind_tv = lower_expression(ctx, args[0])
    sc_tv = lower_expression(ctx, args[1])
    kind_reg = nil
    if kind_tv[:type] in (:raw_int :raw_i64 :raw_u64)
      kind_reg = kind_tv[:value]
    else
      kind_reg = ensure_i64_value(wfn, kind_tv)
    sc_reg = nil
    if sc_tv[:type] in (:raw_int :raw_i64 :raw_u64)
      sc_reg = sc_tv[:value]
    else
      sc_reg = ensure_i64_value(wfn, sc_tv)
    # Field values are arbitrary WValues stored at slot offsets 0..N-1.
    field_vals = []
    i = 2
    nargs = args.size()
    while i < nargs
      f_tv = lower_expression(ctx, args[i])
      field_vals.push(ensure_i64_value(wfn, f_tv))
      i += 1
    ctx[:mod][:ccall_fns]["w_node_alloc"] = 2
    temp = next_temp(wfn)
    emit_wire_slab_alloc_init(wfn, field_vals, kind_reg, sc_reg, temp)
    return typed_value(:i64, temp)

  # ccall("c_function_name", arg1, arg2, ...) → direct call to named C function
  #
  # ARGUMENT ABI — read this before "fixing" a ccall crash. Arguments are
  # passed in whatever machine representation the Tungsten expression already
  # has: a raw machine int (`## i64` local, an int literal, a ccall_nobox
  # result, a pointer) goes across raw; anything else is boxed to a WValue.
  # There is no C signature available here (`ccall_fns` records only arity),
  # so this is the only rule lowering can apply — see doc/SYNTAX_WISHLIST.md
  # "Typed and effectful foreign interfaces" for the declared-signature design
  # that would replace it.
  #
  # The consequence that surprises people: an int *literal* is a raw machine
  # int, so `ccall("f", 1024)` passes an unboxed 1024, while `n = 1024;
  # ccall("f", n)` passes a boxed WValue (an untyped local's storage is a
  # WValue, and analysis.w deliberately keeps `ccall` out of its raw-intrinsic
  # exemption list so such a local is not promoted to a raw slot). That is NOT
  # an oversight to be "fixed" by boxing literals — both directions are
  # load-bearing:
  #   raw  wanted: `ccall("w_int", n)` (the core boxing idiom, n is `## i64`),
  #                `ccall("__w_mmap_as_typed", self, 32)` (core/mmap.w passes a
  #                compile-time raw element encoding, by design — see the
  #                comment there), `w_color_raw`, `w_date`, `w_input_poll`,
  #                `__w_sleep_ms`, `w_ipv4`, `w_duration_ns`.
  #   box  wanted: every C function whose parameter is a WValue, i.e. the large
  #                majority.
  # A C function taking `WValue` mostly survives a raw small int anyway, since
  # w_as_int only sign-extends the low 48 bits and ignores the tag; it is
  # w_to_i64 / w_truthy / anything reaching w_is_bigint that dereferences the
  # raw value as a heap pointer and SIGSEGVs. When a ccall to a WValue-taking
  # helper crashes on a literal, bind the literal to a plain local first (or
  # nest `ccall("w_int", …)`) — do not change the rule here.
  if name == "ccall" && args.size() >= 1
    # First arg must be a string literal — the C function name
    fn_node = args[0]
    if ast_kind(fn_node) != :string
      << "ccall: first argument must be a string literal"
      exit(1)
    fn_name = fn_node.value
    # Only compilers with the shared-array store guard can request
    # sharing. An older bootstrap compiler still gets an eager copy.
    fn_name = "w_array_dup_cow" if fn_name == "w_array_dup"
    # Float#floor, #ceil and #round are ccall("w_float_to_int", Math.floor(x))
    # and so on. Convert Math's raw double without boxing it in between.
    if fn_name == "w_float_to_int" && args.size() == 2 && ast_kind(args[1]) == :call
      math_call = args[1]
      math_recv = math_call.receiver
      if math_call.name in ("floor" "ceil" "round") && math_call.block == nil && math_call.args != nil && math_call.args.size() == 1 && math_recv != nil && ast_kind(math_recv) in (:var :class_ref) && math_recv.name == "Math"
        raw_operand = ensure_raw_f64(wfn, lower_expression(ctx, math_call.args[0]))
        rounded = next_temp(wfn)
        emit_wire_call_libm_f64(wfn, nil, math_call.name, nil, rounded, raw_operand)
        return f64_to_int_emit(wfn, rounded)

    # Top-level fns compile under `__w_<name>` (the seam namespace that
    # lets source fns override weak runtime defaults), and every call to
    # that symbol — ccalls included — rebinds to the source fn. A fn whose
    # body ccalls its OWN mangled name (`-> mkdir_p` wrapping
    # ccall("__w_mkdir_p")) therefore calls itself forever and the binary
    # dies at startup with a bare SIGBUS. Diagnose it here instead.
    if fn_name == wfn[:name]
      << "ccall: target '" + fn_name + "' is the enclosing fn's own compiled symbol (top-level `fn " + ("" + wfn[:source_method]) + "` mangles to `__w_" + ("" + wfn[:source_method]) + "`) — the call would recurse forever; rename the fn"
      exit(1)

    # Register the function for declaration in emitter
    nargs = args.size()
    ctx[:mod][:ccall_fns][fn_name] = nargs - 1

    # Lower remaining args — pass raw machine ints directly (no boxing)
    lowered_args = []
    lowered_arg_types = []
    i = 1
    while i < nargs
      arg_tv = lower_expression(ctx, args[i])
      arg_tv_type = arg_tv[:type]
      if arg_tv_type in (:raw_int :raw_i64 :raw_u64)
        lowered_args.push(arg_tv[:value])
        lowered_arg_types.push("i64")
      elsif arg_tv_type in (:raw_i128 :raw_u128)
        lowered_args.push(arg_tv[:value])
        lowered_arg_types.push("i128")
      else
        lowered_args.push(ensure_i64_value(wfn, arg_tv))
        lowered_arg_types.push("i64")
      i += 1

    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, lowered_arg_types, lowered_args, nil, nil, fn_name, nil, nil, temp)
    return typed_value(:i64, temp)

  # ccall_nobox("c_function_name", arg1, ...) → C function whose return is
  # a raw int64_t, NOT a NaN-boxed WValue.
  #
  # Use this for native helpers that return positions/counts/raw bits and
  # whose result needs to flow into a `## i64:` typed local. Plain ccall
  # tags the result as :i64 (= "WValue holding int") which is correct for
  # C functions returning WValues (w_int, w_runtime_dir, …) but causes a
  # tag-check panic when the result is consumed by the machine-int unbox
  # path. ccall_nobox tags the result as :raw_i64 so machine-int targets
  # cast directly and untyped/WValue targets nanbox at the assignment
  # boundary, without disturbing existing ccall sites.
  if name == "ccall_nobox" && args.size() >= 1
    fn_node = args[0]
    if ast_kind(fn_node) != :string
      << "ccall_nobox: first argument must be a string literal"
      exit(1)
    fn_name = fn_node.value
    # Same self-binding hazard as ccall above.
    if fn_name == wfn[:name]
      << "ccall_nobox: target '" + fn_name + "' is the enclosing fn's own compiled symbol (top-level `fn " + ("" + wfn[:source_method]) + "` mangles to `__w_" + ("" + wfn[:source_method]) + "`) — the call would recurse forever; rename the fn"
      exit(1)
    nargs = args.size()
    ctx[:mod][:ccall_fns][fn_name] = nargs - 1

    lowered_args = []
    lowered_arg_types = []
    i = 1
    while i < nargs
      arg_tv = lower_expression(ctx, args[i])
      arg_tv_type = arg_tv[:type]
      if arg_tv_type in (:raw_int :raw_i64 :raw_u64)
        lowered_args.push(arg_tv[:value])
        lowered_arg_types.push("i64")
      elsif arg_tv_type in (:raw_i128 :raw_u128)
        lowered_args.push(arg_tv[:value])
        lowered_arg_types.push("i128")
      else
        lowered_args.push(ensure_i64_value(wfn, arg_tv))
        lowered_arg_types.push("i64")
      i += 1
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, lowered_arg_types, lowered_args, nil, nil, fn_name, nil, nil, temp)
    # Slab-AST exception: w_node_alloc returns a W_PACKED_NODE WValue,
    # not a raw int. w_node_field_load returns a slab slot value
    # (arbitrary WValue). w_node_singleton and w_ast_bool_cached also
    # return W_PACKED_NODE WValues. Tagging these as a raw integer would
    # have downstream storage call w_int(n) to box, clobbering the
    # high tag bits — the slab handle becomes a fake int and
    # subsequent slab reads SEGV. Returning :i64 marks them as
    # already-boxed so downstream storage passes them through verbatim.
    if ccall_nobox_returns_wvalue?(fn_name)
      return typed_value(:i64, temp)
    # Not :raw_int, whose boxing keeps 48 bits: an address or a hash needs more.
    return typed_value(:raw_i64, temp)

  # ccall_rawargs("c_function_name", ...)
  #
  # Historically documented as "like ccall(), but raw machine-int arguments
  # stay raw instead of being boxed first" — that description was never true:
  # plain ccall already forwards raw machine ints raw (see its ABI note
  # above), so the two forms lower identically today. The spelling is kept
  # because it states the intent at the call site for C helpers with mixed
  # WValue/raw signatures, and because it IS distinct to escape analysis:
  # analysis.w lists ccall_rawargs (not ccall) as a raw-consuming intrinsic,
  # so a raw-int-candidate local passed here keeps its unboxed stack slot
  # instead of being forced back to a WValue.
  if name == "ccall_rawargs" && args.size() >= 1
    fn_node = args[0]
    if ast_kind(fn_node) != :string
      << "ccall_rawargs: first argument must be a string literal"
      exit(1)
    fn_name = fn_node.value
    nargs = args.size()
    ctx[:mod][:ccall_fns][fn_name] = nargs - 1
    lowered_args = []
    lowered_arg_types = []
    i = 1
    while i < nargs
      arg_tv = lower_expression(ctx, args[i])
      arg_tv_type = arg_tv[:type]
      if arg_tv_type in (:raw_int :raw_i64 :raw_u64)
        lowered_args.push(arg_tv[:value])
        lowered_arg_types.push("i64")
      elsif arg_tv_type in (:raw_i128 :raw_u128)
        lowered_args.push(arg_tv[:value])
        lowered_arg_types.push("i128")
      else
        lowered_args.push(ensure_i64_value(wfn, arg_tv))
        lowered_arg_types.push("i64")
      i += 1
    temp = next_temp(wfn)
    emit_wire_call_direct_i64(wfn, lowered_arg_types, lowered_args, nil, nil, fn_name, nil, nil, temp)
    return typed_value(:i64, temp)

  # Typed overloads: resolve by inferred argument types and emit a direct call
  # to the signature-mangled function. This is deliberately static: if the
  # argument types are unknown or no exact overload exists, the normal call path
  # below handles the expression.
  if args != nil && (args.size() > 0 || ctx[:mod][:known_fn_overloads][name] == true)
    nargs = args.size()
    arg_types = inferred_arg_types(args, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
    typed_key = typed_call_signature_key(name, arg_types)
    typed_target = ctx[:mod][:known_calls][typed_key]
    if typed_target == nil
      default_key = typed_default_call_key(ctx[:mod], name, arg_types)
      if default_key == nil
        default_key = typed_widening_call_key(ctx[:mod], name, arg_types)
      if default_key != nil
        typed_key = default_key
        typed_target = ctx[:mod][:known_calls][typed_key]
    if typed_target != nil
      warn_deprecated_once(ctx[:mod][:deprecation_warnings], ctx[:mod][:deprecated_calls][typed_key])
      # Raw-i64 ABI win: the typed-overload key already resolved to a fn
      # registered via lower_method_def's all-i64-params detection. Pass
      # raw ints, get raw return — no nanbox/nanunbox round-trip.
      if ctx[:mod][:raw_callable_fns][typed_key] != nil && !call_has_ast_block?(node)
        return lower_raw_callable_call(ctx, node, typed_key, typed_target, nil, arg_types)

      arg_regs = []
      fresh_boxes = []
      i = 0
      while i < nargs
        val = lower_expression(ctx, args[i])
        reg = ensure_i64_value(wfn, val)
        # A raw machine int boxed here may mint a heap bigint (>2^47 via
        # w_int/w_u64/w_i128/w_u128). The typed callee unboxes the param on
        # entry, so the box is provably dead once the call returns — free
        # it or every wide-valued call leaks one WBigint. Honors the
        # TUNGSTEN_FREE=0 kill switch like every other compiler-inserted
        # free, so corruption triage can rule these out too.
        if val[:type] in (:raw_i64 :raw_u64 :raw_i128 :raw_u128) && env("TUNGSTEN_FREE") != "0"
          fresh_boxes.push(reg)
        arg_regs.push(reg)
        i += 1

      expected_count = ctx[:mod][:known_fn_param_counts][typed_key]
      if expected_count != nil
        while arg_regs.size() < expected_count
          arg_regs.push(w_nil.to_s())
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, arg_regs, nil, nil, typed_target, nil, nil, temp)
      fb = 0
      n_fb = fresh_boxes.size()
      while fb < n_fb
        emit_wire_free_value(wfn, fresh_boxes[fb])
        fb += 1
      return typed_value(:i64, temp)

    has_unknown_arg = false
    ati = 0
    n_at = arg_types.size()
    while ati < n_at
      if arg_types[ati] == nil
        has_unknown_arg = true
      ati += 1

    if has_unknown_arg && ctx[:mod][:known_calls][name] == nil
      arity_key = typed_overload_arity_key(name, nargs)
      if ctx[:mod][:known_typed_overload_counts][arity_key] == 1
        fallback_key = ctx[:mod][:known_unique_typed_overload_keys][arity_key]
        fallback_target = ctx[:mod][:known_calls][fallback_key]
        fallback_types = ctx[:mod][:known_unique_typed_overload_param_types][arity_key]
        if fallback_target != nil && fallback_types != nil
          warn_deprecated_once(ctx[:mod][:deprecation_warnings], ctx[:mod][:deprecated_calls][fallback_key])
          # This is the only resolution path that binds a call to a typed
          # signature WITHOUT the argument types matching it — it is reached
          # precisely because at least one argument's type is unknown. For a
          # typed-array parameter that means the callee's element stride is
          # taken on faith; guard the ones we could not prove (see
          # guard_typed_array_arg / w_check_array_ebits).
          if ctx[:mod][:raw_callable_fns][fallback_key] != nil && !call_has_ast_block?(node)
            return lower_raw_callable_call(ctx, node, fallback_key, fallback_target, fallback_types, arg_types)

          arg_regs = []
          fresh_boxes = []
          i = 0
          while i < nargs
            val = lower_expression(ctx, args[i])
            reg = ensure_i64_value(wfn, val)
            # TUNGSTEN_FREE=0 kill switch — same rationale as the typed
            # direct-call path above.
            if val[:type] in (:raw_i64 :raw_u64 :raw_i128 :raw_u128) && env("TUNGSTEN_FREE") != "0"
              fresh_boxes.push(reg)
            actual_t = arg_types[i]
            if actual_t == nil && !(is_ast_node?(args[i]) && ast_kind(args[i]) == :ivar) && is_typed_array_type?(val[:type])
              actual_t = val[:type]
            reg = guard_typed_array_arg(ctx, reg, fallback_types[i], actual_t, name, i)
            arg_regs.push(reg)
            i += 1

          temp = next_temp(wfn)
          emit_wire_call_direct_i64(wfn, nil, arg_regs, nil, nil, fallback_target, nil, nil, temp)
          fb = 0
          n_fb = fresh_boxes.size()
          while fb < n_fb
            emit_wire_free_value(wfn, fresh_boxes[fb])
            fb += 1
          return typed_value(:i64, temp)

  # A method already declared on the enclosing class wins over a same-spelled
  # top-level binding. Module variables are predeclared so nested scopes can
  # read them, but that must not turn a lexical `sha256(a, b, c, d)` call in
  # `Crypto:PBKDF2` into a call through an unrelated top-level `sha256` local.
  # Preserve access to top-level closures when the class has no such method.
  if ctx[:class_name] != nil && node.block == nil
    if ctx[:is_class_method] == true
      static_info = known_static_method_for(ctx[:mod], ctx[:class_name] + "." + name, args.size())
      if static_info != nil
        return lower_direct_static_method_call(ctx, static_info, Tungsten:AST:Self.new, args)
    elsif class_has_instance_method?(ctx[:mod], ctx[:class_name], name)
      self_node = Tungsten:AST:Call.new(Tungsten:AST:Self.new, name, args, nil)
      self_node.loc = node.loc
      return lower_method_call(ctx, self_node)

  # Variable holding a closure: load and dispatch via w_closure_call_<n>.
  # User wrote `inc()` where `inc` is a local/top-level variable (typically
  # assigned `inc = -> () body`); invoke it as a closure.
  if name_is_local_var?(wfn, ctx, name) && ctx[:mod][:known_calls][name] == nil && ctx[:mod][:known_pure_calls][name] == nil && ctx[:mod][:known_classes][name] == nil
    # The parser reads a bare `ro` or `rw` as a call, so `x()` may also be a
    # plain read of the variable, such as the index in `arr[ro]`. Unless the
    # variable is known to hold a closure (closure_bindings), what it holds
    # decides: w_variable_call calls a closure and answers any other value.
    nargs = args.size()
    if nargs == 0 && node.block == nil && (ctx[:closure_bindings] == nil || ctx[:closure_bindings][name] == nil)
      held = lower_var(ctx, Tungsten:AST:Var.new(name))
      return held if held[:type] != :i64
      temp = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [ensure_i64_value(wfn, held)], nil, nil, "w_variable_call", nil, nil, temp)
      return typed_value(:i64, temp)
    closure_tv = lower_var(ctx, Tungsten:AST:Var.new(name))
    closure_reg = ensure_i64_value(wfn, closure_tv)
    arg_regs = []
    i = 0
    while i < nargs
      val = lower_expression(ctx, args[i])
      arg_regs.push(ensure_i64_value(wfn, val))
      i += 1
    temp = next_temp(wfn)
    if arg_regs.size() == 0
      emit_wire_call_direct_i64(wfn, nil, [closure_reg], nil, nil, "w_closure_call_0", nil, nil, temp)
    elsif arg_regs.size() == 1
      emit_wire_call_direct_i64(wfn, nil, [closure_reg, arg_regs[0]], nil, nil, "w_closure_call_1", nil, nil, temp)
    elsif arg_regs.size() == 2
      emit_wire_call_direct_i64(wfn, nil, [closure_reg, arg_regs[0], arg_regs[1]], nil, nil, "w_closure_call_2", nil, nil, temp)
    elsif arg_regs.size() == 3
      emit_wire_call_direct_i64(wfn, nil, [closure_reg, arg_regs[0], arg_regs[1], arg_regs[2]], nil, nil, "w_closure_call_3", nil, nil, temp)
    elsif arg_regs.size() == 4
      emit_wire_call_direct_i64(wfn, nil, [closure_reg, arg_regs[0], arg_regs[1], arg_regs[2], arg_regs[3]], nil, nil, "w_closure_call_4", nil, nil, temp)
    else
      raise compile_error_for_node(:E_LOWER_CLOSURE_CALL_ARITY, "closure call '" + name + "' supports 0..4 args, got " + arg_regs.size().to_s(), ctx[:source_path], node)
    return typed_value(:i64, temp)

  # Constructor sugar: a bare call naming a class builds an instance, inside a
  # class's own methods too — Point(3, 4, 5) ≡ Point.new(3, 4, 5).
  if ctx[:mod][:known_calls][name] == nil && ctx[:mod][:known_fn_param_counts][name] == nil
    ctor_class = nil
    if ctx[:mod][:known_classes][name] != nil
      ctor_class = name
    elsif ctx[:class_name] != nil
      ctor_class = resolve_class_in_namespace(ctx[:mod], ctx[:class_name], name)
    if ctor_class != nil && (ctx[:class_name] == nil || !class_has_instance_method?(ctx[:mod], ctx[:class_name], name))
      ctor = Tungsten:AST:Call.new(Tungsten:AST:ClassRef.new(ctor_class), "new", node.args, node.block)
      ctor.loc = node.loc
      return lower_call(ctx, ctor)

  # Inside a class method: implicit self dispatch for non-top-level calls
  if ctx[:class_name] != nil && ctx[:mod][:known_calls][name] == nil && ctx[:mod][:known_pure_calls][name] == nil
    self_node = Tungsten:AST:Call.new(Tungsten:AST:Self.new, name, args, node.block)
    self_node.loc = node.loc
    return lower_method_call(ctx, self_node)

  warn_deprecated_once(ctx[:mod][:deprecation_warnings], ctx[:mod][:deprecated_calls][name])

  # Raw-i64 ABI: when callee is a `## i64:`-annotated top-level fn, pass
  # raw ints directly and tag the return as :raw_i64. The boxing round-
  # trip across the call boundary disappears — the caller's raw register
  # is consumed verbatim by the callee, the callee's raw return becomes
  # the caller's raw value. LLVM still sees a regular `call i64 @fn(i64,
  # i64, ...)`, but with no nanbox/nanunbox ops bracketing the call,
  # cross-fn LTO can fold the arithmetic.
  raw_target = ctx[:mod][:raw_callable_fns][name]
  if raw_target != nil && !call_has_ast_block?(node)
    return lower_raw_callable_call(ctx, node, name, raw_target, nil, nil)

  # `use math/globals` alias: a bare call to a registered exact-delegation
  # alias lowers as the Math intrinsic itself — raw f64 operands hit
  # call_libm_f64 instead of boxing through the wrapper fn. Semantics are
  # identical to calling the wrapper (its body is the same Math call).
  if receiver == nil && node.block == nil && args != nil && ctx[:mod][:math_alias_fns] != nil && ctx[:mod][:math_alias_fns][name] == true
    math_runtime = math_intrinsic_runtime_name(name, args.size())
    if math_runtime != nil
      math_lowered = lower_math_intrinsic_call(ctx, name, math_runtime, args)
      if math_lowered != nil
        return math_lowered

  if receiver == nil && ctx[:mod][:known_fn_defs][name] != nil
    literal = node.block
    if literal == nil && args.size() > 0 && is_ast_node?(args[args.size() - 1]) && ast_kind(args[args.size() - 1]) == :block
      literal = args[args.size() - 1]
    if literal != nil
      plan = callback_consumer(ctx, node, literal)
      if plan != nil
        return lower_callback_consumer(ctx, node, plan)

  # Known function → direct call. A `*rest` parameter is one physical
  # Array slot in the callee ABI, so collect the source call's middle args
  # before emitting the direct LLVM call.
  splat_info = ctx[:mod][:known_fn_splat_info][name]
  if splat_info != nil
    pack_count = splat_info[:param_count]
    if node.block != nil && splat_info[:block_param_index] >= 0
      pack_count -= 1
    kw_count = splat_info[:kw_count]
    if kw_count == nil
      kw_count = 0
    arg_regs = lower_splat_call_arg_regs(ctx, args, splat_info[:splat_index], pack_count, kw_count)
  else
    arg_regs = []
    i = 0
    nargs = args.size()
    while i < nargs
      val = lower_expression(ctx, args[i])
      arg_regs.push(ensure_i64_value(wfn, val))
      i += 1

  # Compile-time arity contract of a statically known source function.
  # Without it a short call was nil-padded below and a long call died at
  # emit time with an internal WIRE contract mismatch.
  fn_def = ctx[:mod][:known_fn_defs][name]
  if fn_def != nil
    check_static_call_arity(ctx, node, fn_def, "'" + name + "'", args.size())

  # Pad with nil for missing keyword/default params BEFORE appending the
  # trailing block closure (the physical block slot is always last, matching
  # lower_direct_static_method_call).
  cblk = node.block
  has_cblk = cblk != nil && is_ast_node?(cblk)
  expected = ctx[:mod][:known_fn_param_counts][name]
  if expected != nil
    pad_to = expected
    if has_cblk
      pad_to -= 1
    while arg_regs.size() < pad_to
      arg_regs.push(w_nil.to_s())

  leave = nil
  if has_cblk
    materialize_bindings(ctx)
    leave = open_block_break(ctx, cblk)
    closure_tv = lower_block_closure(ctx, cblk, nil, call_keeps_block?(ctx, node), block_break_frame(leave))
    closure_reg = ensure_i64_value(wfn, closure_tv)
    arg_regs.push(closure_reg)

  temp = next_temp(wfn)
  # Mangle name for compiled functions
  target = "__w_" + mangle_method_name(name)
  if ctx[:mod][:known_calls][name] != nil
    target = ctx[:mod][:known_calls][name]
  elsif ctx[:mod][:known_fn_param_counts][name] == nil
    # Truly unknown call. If the name is a well-known idiom from another
    # language, teach the translation now instead of failing at link time
    # with an inscrutable missing __w_ symbol.
    if foreign_name_hint(name) != nil
      raise compile_error_for_node(:E_LOWER_FOREIGN_IDIOM, unknown_function_message(name, []), ctx[:source_path], node)
    # A typed fn of this name and arity IS declared, but the inferred argument
    # types matched no declared signature, so resolution fell through to the
    # unmangled `__w_NAME` symbol — which is never emitted for a typed def.
    # Left alone, that dies at link time as "Undefined symbols: ___w_NAME",
    # miles from the call. Name the mismatch here instead.
    #
    # The case worth calling out: handing a fn declared `i64[]` an array whose
    # elements are 32-bit. Both are the same LLVM i64 handle, so nothing before
    # the linker notices that the callee will stride 8 bytes through 4-byte
    # slots.
    typed_arity_key = typed_overload_arity_key(name, args.size())
    if ctx[:mod][:known_typed_overload_counts][typed_arity_key] != nil
      got_types = inferred_arg_types(args, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      declared_types = ctx[:mod][:known_unique_typed_overload_param_types][typed_arity_key]
      mismatch_msg = "no declared signature of '" + name + "' accepts (" + type_signature_display(got_types) + ")"
      if ctx[:mod][:known_typed_overload_counts][typed_arity_key] == 1 && declared_types != nil
        mismatch_msg = mismatch_msg + "; it is declared (" + type_signature_display(declared_types) + ")"
      raise compile_error_for_node(:E_LOWER_TYPED_ARG_MISMATCH, mismatch_msg, ctx[:source_path], node)
    # No known call, class, idiom hint, or typed-overload group — and not
    # one of the special-named intrinsics handled below. Left alone this
    # would fabricate a `__w_NAME` call, auto-declare it, and die at LINK
    # time as "Undefined symbols: ___w_NAME" (or worse, get silently
    # DCE'd at higher opt levels and never die at all — a spec `use`-ing
    # emitter.w standalone shipped exactly that way). Every legitimate
    # runtime bridge is seeded into known_calls; anything else is an
    # unknown function and must fail HERE, at the call site.
    if name != "wymix"
      if class_like_name?(name)
        raise compile_error_with_span(:E_LOWER_UNDEFINED_NAME, undefined_name_message(name, class_name_candidates(ctx[:mod][:known_classes])), ctx[:source_path], node.line, node.col, name.size())
      raise compile_error_with_span(:E_LOWER_UNKNOWN_FN, unknown_function_message(name, ctx[:mod][:known_fn_defs].keys()), ctx[:source_path], node.line, node.col, name.size())

  # Inline wymix: 128-bit multiply, XOR high and low halves.
  # Returns i48 NaN-boxed integer (truncated to 48 bits for safe chaining).
  if name == "wymix" && arg_regs.size() == 2
    a_ext = next_temp(wfn)
    b_ext = next_temp(wfn)
    prod = next_temp(wfn)
    lo = next_temp(wfn)
    hi_128 = next_temp(wfn)
    hi = next_temp(wfn)
    xor_raw = next_temp(wfn)
    emit_wire_zext_i64_i128(wfn, a_ext, arg_regs[0])
    emit_wire_zext_i64_i128(wfn, b_ext, arg_regs[1])
    emit_wire_mul_i128(wfn, a_ext, b_ext, prod)
    emit_wire_trunc_i128_i64(wfn, lo, prod)
    emit_wire_lshr_i128(wfn, 64, hi_128, prod)
    emit_wire_trunc_i128_i64(wfn, hi, hi_128)
    emit_wire_xor_i64(wfn, lo, hi, xor_raw)
    # NaN-box as i48 integer (mask to payload + tag)
    result_tv = nanbox_int_emit(wfn, xor_raw)
    return result_tv

  # Memoized pure function call (fn keyword, arity <= 2).
  # Kwargs calls skip the memo: the group is a hash whose WValue identity
  # (pointer) is not a stable memo key — a reuse-site hash literal keeps
  # its pointer across iterations while its contents change.
  pure_target = ctx[:mod][:known_pure_calls][name]
  if pure_target != nil && arg_regs.size() <= 2 && !call_args_has_kwargs?(node.args)
    memo_global = ctx[:mod][:fn_memo_tables][name]
    mark_memo_table_used(ctx[:mod], name)
    memo_ptr = next_temp(wfn)
    emit_wire_load_memo_ptr(wfn, memo_global, memo_ptr)
    if arg_regs.size() == 0
      emit_wire_memo_call0_i64(wfn, target, memo_ptr, temp)
    elsif arg_regs.size() == 1
      emit_wire_memo_call1_i64(wfn, arg_regs, target, memo_ptr, temp)
    else
      emit_wire_memo_call2_i64(wfn, arg_regs, target, memo_ptr, temp)
    return close_block_break(ctx, leave, typed_value(:i64, temp))

  emit_wire_call_direct_i64(wfn, nil, arg_regs, nil, nil, target, nil, nil, temp)
  if target == "__w_exit"
    emit_wire_unreachable(wfn)
  close_block_break(ctx, leave, typed_value(:i64, temp))

-> static_param_type(static_info, index)
  pts = static_info[:param_types]
  if pts != nil && index < pts.size()
    return pts[index]
  nil

-> lower_raw_callable_call(ctx, node, call_key, raw_target, fallback_types = nil, arg_types = nil)
  wfn = ctx[:func]
  args = node.args
  if args == nil
    args = []
  nargs = args.size()
  pkinds = ctx[:mod][:raw_fn_param_kinds][call_key]
  arg_regs = []
  llvm_arg_types = []
  has_float_arg = false
  i = 0
  while i < nargs
    arg_node = args[i]
    arg_tv = lower_expression(ctx, arg_node)
    pkind = pkinds != nil && i < pkinds.size() ? pkinds[i] : nil
    if pkind == :f64
      arg_regs.push(ensure_raw_f64(wfn, arg_tv))
      llvm_arg_types.push("double")
      has_float_arg = true
    elsif pkind == :f32
      arg_regs.push(ensure_raw_f32(wfn, arg_tv))
      llvm_arg_types.push("float")
      has_float_arg = true
    elsif pkind == :arr
      if fallback_types != nil
        actual_t = arg_types != nil && i < arg_types.size() ? arg_types[i] : nil
        if actual_t == nil && !(is_ast_node?(arg_node) && ast_kind(arg_node) == :ivar) && is_typed_array_type?(arg_tv[:type])
          actual_t = arg_tv[:type]
        arg_regs.push(guard_typed_array_arg(ctx, ensure_i64_value(wfn, arg_tv), fallback_types[i], actual_t, node.name, i))
      else
        arg_regs.push(ensure_i64_value(wfn, arg_tv))
      llvm_arg_types.push("i64")
    elsif pkind == :boxed
      arg_regs.push(ensure_i64_value(wfn, arg_tv))
      llvm_arg_types.push("i64")
    elsif pkind == :arrptr
      handle = ensure_i64_value(wfn, arg_tv)
      if fallback_types != nil
        actual_t = arg_types != nil && i < arg_types.size() ? arg_types[i] : nil
        if actual_t == nil && !(is_ast_node?(arg_node) && ast_kind(arg_node) == :ivar) && is_typed_array_type?(arg_tv[:type])
          actual_t = arg_tv[:type]
        handle = guard_typed_array_arg(ctx, handle, fallback_types[i], actual_t, node.name, i)
      tda = next_temp(wfn)
      emit_wire_ta_data_addr(wfn, tda, handle)
      arg_regs.push(tda)
      llvm_arg_types.push("i64")
    else
      hint_t = nil
      if fallback_types != nil && i < fallback_types.size()
        hint_t = fallback_types[i]
      elsif arg_types != nil && i < arg_types.size()
        hint_t = arg_types[i]
      else
        hint_t = infer_type(arg_node, ctx[:var_types], ctx[:mod][:fn_return_types], lowering_infer_maps)
      arg_regs.push(ensure_raw_machine_int(wfn, arg_tv, :i64, hint_t))
      llvm_arg_types.push("i64")
    i += 1
  expected_raw = ctx[:mod][:known_fn_param_counts][call_key]
  if expected_raw != nil
    while arg_regs.size() < expected_raw
      idx_pad = arg_regs.size()
      pad_kind = pkinds != nil && idx_pad < pkinds.size() ? pkinds[idx_pad] : nil
      if pad_kind == :f64
        arg_regs.push("0.0")
        llvm_arg_types.push("double")
        has_float_arg = true
      elsif pad_kind == :f32
        arg_regs.push("0.0")
        llvm_arg_types.push("float")
        has_float_arg = true
      else
        arg_regs.push("0")
        llvm_arg_types.push("i64")
  temp = next_temp(wfn)
  raw_return = ctx[:mod][:fn_return_types][call_key]
  emit_machine_call_return(wfn, raw_return, has_float_arg ? llvm_arg_types : nil, arg_regs, raw_target, temp)
  if raw_return in (:f64 :raw_f64)
    return typed_value(:raw_f64, temp)
  if raw_return in (:f32 :raw_f32)
    return typed_value(:raw_f32, temp)
  if raw_return == :bool
    return typed_value(:i64, temp)
  if is_u128_type(raw_return)
    return typed_value(:raw_u128, temp)
  if is_i128_type(raw_return)
    return typed_value(:raw_i128, temp)
  if is_u64_type(raw_return)
    return typed_value(:raw_u64, temp)
  typed_value(:raw_i64, temp)

# Lower source arguments exactly once, then reshape them to the physical ABI
# of a definition containing `*rest`: fixed leading slots, one boxed Array for
# the collected middle positional args, right-aligned trailing positional slots,
# then keyword slots (placing any trailing kwargs hash in the first keyword
# slot so w_kwargs_remap12 maps every keyword param by name).
-> lower_splat_call_arg_regs(ctx, args, splat_index, param_count, kw_count = 0)
  wfn = ctx[:func]
  source_regs = []
  i = 0
  nargs = args.size()
  while i < nargs
    val = lower_expression(ctx, args[i])
    source_regs.push(ensure_i64_value(wfn, val))
    i += 1

  n_source = source_regs.size()
  has_kwh = false
  kwh_reg = w_nil.to_s()
  if kw_count > 0 && n_source > 0
    last_arg = args[n_source - 1]
    if is_ast_node?(last_arg) && ast_kind(last_arg) == :hash_literal && last_arg.from_kwargs == true
      has_kwh = true
      kwh_reg = source_regs[n_source - 1]
      n_source -= 1

  trailing_pos = param_count - splat_index - 1 - kw_count
  if trailing_pos < 0
    trailing_pos = 0

  out = []
  i = 0
  while i < splat_index
    if i < n_source
      out.push(source_regs[i])
    else
      out.push(w_nil.to_s())
    i += 1

  rest_count = n_source - splat_index - trailing_pos
  if rest_count < 0
    rest_count = 0
  rest = next_temp(wfn)
  if rest_count == 0
    emit_wire_call_direct_i64(wfn, nil, [], nil, nil, "w_array_new_empty", nil, nil, rest)
  else
    emit_wire_call_direct_i64(wfn, nil, ["65", rest_count.to_s()], nil, nil, "w_array_new_uninit_sized", nil, nil, rest)
    ri = 0
    while ri < rest_count
      stored = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [rest, ri.to_s(), source_regs[splat_index + ri]], nil, nil, "__w_array_lit_store", nil, nil, stored)
      ri += 1
  out.push(rest)

  ti = 0
  while ti < trailing_pos
    source_index = n_source - trailing_pos + ti
    if source_index >= splat_index && source_index < n_source
      out.push(source_regs[source_index])
    else
      out.push(w_nil.to_s())
    ti += 1

  ki = 0
  while ki < kw_count
    if ki == 0 && has_kwh
      out.push(kwh_reg)
    else
      out.push(w_nil.to_s())
    ki += 1
  out

-> lower_direct_static_method_call(ctx, static_info, recv_node, args, call = nil)
  wfn = ctx[:func]
  block = call == nil ? nil : call.block
  receiver_val = lower_expression(ctx, recv_node)
  if static_info[:deprecation] != nil
    warn_deprecated_once(ctx[:mod][:deprecation_warnings], static_info[:deprecation])
  receiver_reg = ensure_i64_value(wfn, receiver_val)
  call_args = args
  if call_args == nil
    call_args = []

  arg_regs = [receiver_reg]
  if static_info[:splat_index] != nil && static_info[:splat_index] >= 0
    pack_count = static_info[:param_count]
    if block != nil && static_info[:block_param_index] != nil && static_info[:block_param_index] >= 0
      pack_count -= 1
    skw = static_info[:kw_count]
    if skw == nil
      skw = 0
    packed = lower_splat_call_arg_regs(ctx, call_args, static_info[:splat_index], pack_count, skw)
    pi = 0
    n_packed = packed.size()
    while pi < n_packed
      arg_regs.push(packed[pi])
      pi += 1
  else
    i = 0
    n_call_args = call_args.size()
    is_raw_abi = static_info[:raw_abi] == true
    while i < n_call_args
      param_type = static_param_type(static_info, i)
      if is_raw_abi && is_machine_int64_type(param_type)
        arg_regs.push(lower_machine_int_expression(ctx, call_args[i], param_type))
      else
        arg_val = lower_expression(ctx, call_args[i])
        arg_regs.push(ensure_i64_value(wfn, arg_val))
      i += 1

  # The physical block slot is always last. Source calls keep an attached
  # block separate from their positional args, so fill any omitted defaults
  # before materializing and appending the closure.
  pad_to = static_info[:arity]
  if block != nil
    pad_to -= 1
  while arg_regs.size() < pad_to
    arg_regs.push(w_nil.to_s())
  leave = nil
  if block != nil
    materialize_bindings(ctx)
    leave = open_block_break(ctx, block)
    closure_tv = lower_block_closure(ctx, block, nil, call_keeps_block?(ctx, call), block_break_frame(leave))
    arg_regs.push(ensure_i64_value(wfn, closure_tv))

  temp = next_temp(wfn)

  # `fn`-defined class methods get the same memoization dispatch as
  # top-level fn defs: w_memo_lookup keyed by (self, args...). Only
  # applicable when arity ≤ 2 (the runtime exposes memo_call0/1/2_i64
  # variants); over that, fall back to a direct call.
  static_key = nil
  static_fn_name = static_info[:fn_name]
  if block == nil && static_info[:from_fn] == true && arg_regs.size() <= 2 && !call_args_has_kwargs?(args)
    pure_calls = ctx[:mod][:known_pure_calls]
    keys = pure_calls.keys()
    ki = 0
    n_keys = keys.size()
    while ki < n_keys
      k = keys[ki]
      if pure_calls[k] == static_fn_name
        static_key = k
        break
      ki += 1
  if static_key != nil
    memo_global = ctx[:mod][:fn_memo_tables][static_key]
    mark_memo_table_used(ctx[:mod], static_key)
    memo_ptr = next_temp(wfn)
    emit_wire_load_memo_ptr(wfn, memo_global, memo_ptr)
    if arg_regs.size() == 1
      emit_wire_memo_call1_i64(wfn, arg_regs, static_fn_name, memo_ptr, temp)
    elsif arg_regs.size() == 2
      emit_wire_memo_call2_i64(wfn, arg_regs, static_fn_name, memo_ptr, temp)
    else
      emit_wire_memo_call0_i64(wfn, static_fn_name, memo_ptr, temp)
  else
    emit_wire_call_direct_i64(wfn, nil, arg_regs, nil, nil, static_fn_name, nil, nil, temp)

  static_return_type = static_info[:return_type]
  if static_info[:raw_abi] == true && static_return_type != nil && is_machine_int64_type(static_return_type)
    return close_block_break(ctx, leave, typed_value(raw_machine_value_type(static_return_type), temp))
  close_block_break(ctx, leave, typed_value(:i64, temp))

-> lower_inline_array_iterator_call(ctx, recv_node, method_name, block)
  if block == nil || !is_ast_node?(block) || ast_kind(block) != :block
    return nil
  if !inline_array_iterator_method?(method_name)
    return nil
  # Inlining collapses the per-invocation block param into one enclosing
  # frame slot. If the body creates an escaping closure (go / bare lambda /
  # Thread.new) capturing it, every closure would alias the LAST iteration's
  # value. Fall back to the real closure path (fresh frame per element).
  if block_spawns_escaping_closure?(ctx, block)
    return nil
  # The loop below has no place for the value of a `next`.
  if method_name != "each" && next_with_value?(block.body)
    return nil

  wfn = ctx[:func]
  param_name = inline_block_param_name(block, ctx)

  receiver_val = lower_expression(ctx, recv_node)
  receiver_reg = ensure_i64_value(wfn, receiver_val)
  size_box = next_temp(wfn)
  emit_wire_call_direct_i64(wfn, nil, [receiver_reg], nil, nil, "w_array_size", nil, nil, size_box)
  size_raw = nanunbox_int_emit(wfn, size_box)

  result_ptr = nil
  default_result = w_nil.to_s()
  if method_name == "all?"
    default_result = w_true.to_s()
  elsif method_name == "any?"
    default_result = w_false.to_s()
  elsif method_name == "none?"
    default_result = w_true.to_s()
  if method_name != "each"
    result_ptr = ensure_var_slot(wfn, "__array_iter_result." + next_label(wfn, "air"))
    emit_wire_store_i64(wfn, result_ptr, default_result)

  materialize_bindings(ctx)

  # This loop is an inlined lexical block, not the enclosing function body.
  # A block-local register (including a ## recycle temp) must not escape into
  # the next sibling CFG and be materialized from a path it does not dominate.
  # materialize_bindings leaves only pristine raw parameter registers live;
  # preserve that uncommon map and otherwise let the body reuse the empty map.
  # At exit the body map is discarded in O(1), avoiding a keys()/delete scan
  # for every inlined iterator during self-host compilation.
  outer_bindings = ctx[:bindings]
  iterator_has_outer_bindings = outer_bindings.size() > 0
  if iterator_has_outer_bindings
    ctx[:bindings] = {}

  # The block parameter's temporary unknown type must not overwrite an outer
  # fact for the same name.
  outer_var_types = ctx[:var_types]
  iterator_absent_type = :__inline_iterator_absent_type
  iterator_saved_param_type = iterator_absent_type
  if param_name != nil && outer_var_types.has_key?(param_name)
    iterator_saved_param_type = outer_var_types[param_name]

  # An iterator parameter shadows an equally named unboxed variable from an
  # enclosing while loop. Copy that normally tiny map only on an actual name
  # collision; the overwhelmingly common path keeps the original by reference.
  outer_unboxed_vars = ctx[:unboxed_vars]
  if outer_unboxed_vars != nil && param_name != nil && outer_unboxed_vars[param_name] != nil
    iterator_unboxed_vars = {}
    unboxed_names = outer_unboxed_vars.keys()
    uni = 0
    n_unboxed = unboxed_names.size()
    while uni < n_unboxed
      unboxed_name = unboxed_names[uni]
      if unboxed_name != param_name
        iterator_unboxed_vars[unboxed_name] = outer_unboxed_vars[unboxed_name]
      uni += 1
    ctx[:unboxed_vars] = iterator_unboxed_vars

  pre_label = next_label(wfn, "array.iter.pre")
  header_label = next_label(wfn, "array.iter.hdr")
  body_label = next_label(wfn, "array.iter.body")
  inc_label = next_label(wfn, "array.iter.inc")
  exit_label = next_label(wfn, "array.iter.exit")

  emit_wire_br(wfn, pre_label, nil, nil)
  start_block(wfn, pre_label)
  emit_wire_br(wfn, header_label, nil, nil)

  start_block(wfn, header_label)
  idx_raw = next_temp(wfn)
  idx_next = next_temp(wfn)
  emit_wire_phi_i64(wfn, pre_label, "0", inc_label, idx_next, idx_raw)
  cmp = next_temp(wfn)
  emit_wire_icmp_i64(wfn, idx_raw, "slt", size_raw, cmp)
  emit_wire_cond_br(wfn, cmp, exit_label, nil, body_label)

  start_block(wfn, body_label)
  iterator_recycle_depth = wfn[:scope_recycle_stack].size()
  iterator_sid = next_scope_id(wfn)
  emit_scope_push(wfn, iterator_sid, block.body)
  idx_boxed = nanbox_int_emit(wfn, idx_raw)
  scratch = []
  si = 0
  while si < 10
    scratch.push(next_temp(wfn))
    si += 1
  elem = next_temp(wfn)
  emit_wire_array_get_inline(wfn, receiver_reg, idx_boxed[:value], scratch, elem)
  iter_bparams = block.params
  if iter_bparams != nil && iter_bparams.size() > 1
    # ->(a, b): destructure the yielded element across the declared params
    # (Ruby proc semantics; missing → nil), matching w_closure_call_1.
    dpi = 0
    n_bparams = iter_bparams.size()
    while dpi < n_bparams
      dp_name = iter_bparams[dpi]
      if is_ast_node?(dp_name)
        dp_name = dp_name.name
      dp_val = next_temp(wfn)
      emit_wire_call_direct_i64(wfn, nil, [elem, dpi.to_s()], nil, nil, "w_destructure_index", nil, nil, dp_val)
      dp_ptr = ensure_var_slot(wfn, dp_name)
      emit_wire_store_i64(wfn, dp_ptr, dp_val)
      ctx[:bindings][dp_name] = nil
      ctx[:var_types][dp_name] = nil
      dpi += 1
  elsif param_name != nil
    ptr = ensure_var_slot(wfn, param_name)
    emit_wire_store_i64(wfn, ptr, elem)
    ctx[:bindings][param_name] = nil
    ctx[:var_types][param_name] = nil

  # `next` gives nil for the element, which settles `all?`; and a `break` ends
  # the call, whose value is then nil (open_block_break).
  skip_label = inc_label
  unmet_label = nil
  if method_name == "all?" && each_body_break?(block.body, :next)
    unmet_label = next_label(wfn, "array.iter.unmet")
    skip_label = unmet_label
  push_loop_with_recycle_depth(wfn, exit_label, skip_label, nil, iterator_recycle_depth)
  current_loop(wfn)[:with_result] = result_ptr

  body = block.body
  if body != nil && body.size() > 0
    n_body = body.size()
    if method_name == "each"
      bi = 0
      while bi < n_body
        if block_terminated(wfn)
          break
        lower_statement(ctx, body[bi])
        bi += 1
    else
      bi = 0
      n_body_m1 = n_body - 1
      while bi < n_body_m1
        if block_terminated(wfn)
          break
        lower_statement(ctx, body[bi])
        bi += 1
      if !block_terminated(wfn)
        pred_val = lower_expression(ctx, body[n_body_m1])
      if !block_terminated(wfn)
        if pred_val[:type] == :i1
          pred_bool = pred_val[:value]
        else
          pred_reg = ensure_i64_value(wfn, pred_val)
          pred_bool = next_temp(wfn)
          emit_wire_truthy_inline(wfn, pred_bool, pred_reg)

        # Predicate result and `elem` are now materialized. Recycle this
        # iteration's lexical values once before either the continue or hit
        # edge; no cleanup temp then leaks into the zero-iteration exit path.
        emit_scope_pop(wfn, iterator_sid)
        hit_label = next_label(wfn, "array.iter.hit")
        if method_name == "all?"
          emit_wire_cond_br(wfn, pred_bool, hit_label, nil, inc_label)
          start_block(wfn, hit_label)
          emit_wire_store_i64(wfn, result_ptr, w_false.to_s())
          emit_wire_br(wfn, exit_label, nil, nil)
        elsif method_name == "none?"
          emit_wire_cond_br(wfn, pred_bool, inc_label, nil, hit_label)
          start_block(wfn, hit_label)
          emit_wire_store_i64(wfn, result_ptr, w_false.to_s())
          emit_wire_br(wfn, exit_label, nil, nil)
        elsif method_name == "any?"
          emit_wire_cond_br(wfn, pred_bool, inc_label, nil, hit_label)
          start_block(wfn, hit_label)
          emit_wire_store_i64(wfn, result_ptr, w_true.to_s())
          emit_wire_br(wfn, exit_label, nil, nil)
        else
          emit_wire_cond_br(wfn, pred_bool, inc_label, nil, hit_label)
          start_block(wfn, hit_label)
          emit_wire_store_i64(wfn, result_ptr, elem)
          emit_wire_br(wfn, exit_label, nil, nil)

  pop_loop(wfn)

  if !block_terminated(wfn)
    emit_scope_pop(wfn, iterator_sid)
    emit_wire_br(wfn, inc_label, nil, nil)
  else
    # break/next/return already emitted runtime cleanup for the abandoned
    # iteration; restore only the lowering stack before building sibling CFG.
    restore_recycle_scope_depth(wfn, iterator_recycle_depth)
  if unmet_label != nil
    start_block(wfn, unmet_label)
    emit_wire_store_i64(wfn, result_ptr, w_false.to_s())
    emit_wire_br(wfn, exit_label, nil, nil)
  start_block(wfn, inc_label)
  emit_wire_add_i64(wfn, idx_raw, "1", idx_next)
  emit_wire_br(wfn, header_label, nil, nil)

  start_block(wfn, exit_label)
  if iterator_has_outer_bindings
    ctx[:bindings] = outer_bindings
  else
    ctx[:bindings] = {}
  if param_name != nil
    if iterator_saved_param_type == iterator_absent_type
      outer_var_types.delete(param_name)
    else
      outer_var_types[param_name] = iterator_saved_param_type
  ctx[:var_types] = outer_var_types
  ctx[:unboxed_vars] = outer_unboxed_vars
  if method_name == "each"
    return typed_value(:i64, receiver_reg)
  result = next_temp(wfn)
  emit_wire_load_i64(wfn, result_ptr, result)
  typed_value(:i64, result)

# -- I/O --

# node.value is a LIST of value-nodes (`<< a, b, c`); print each on its own
# line. When produce_value, the statement's value is the last print's result.
-> lower_puts(ctx, node, produce_value = true)
  wfn = ctx[:func]
  values = node.value
  result = nil
  i = 0
  n = values.size()
  while i < n
    val = lower_expression(ctx, values[i])
    val_reg = ensure_i64_value(wfn, val)
    if produce_value && i == n - 1
      temp = next_temp(wfn)
      emit_wire_puts_i64(wfn, temp, val_reg)
      result = typed_value(:i64, temp)
    else
      emit_wire_puts_i64(wfn, nil, val_reg)
    i += 1
  result

-> lower_print(ctx, node, produce_value = true)
  wfn = ctx[:func]
  val = lower_expression(ctx, node.value)
  val_reg = ensure_i64_value(wfn, val)
  if produce_value
    temp = next_temp(wfn)
    emit_wire_print_i64(wfn, temp, val_reg)
    return typed_value(:i64, temp)
  emit_wire_print_i64(wfn, nil, val_reg)
  nil

-> inline_block_param_name(block, ctx)
  params = block.params
  if params == nil || params.size() == 0
    params = lower_block_free_vars(block, ctx)
  if params == nil || params.size() == 0
    return nil
  param = params[0]
  if is_ast_node?(param)
    return param.name
  param

# ── Explicit partial application ─────────────────────────────────────────
# A bare `_` argument is a placeholder: `add(1, _)` is the lambda
# `->(x) add(1, x)`, one parameter per placeholder in argument order. This
# is a pure desugar, so it costs nothing when unused and it never changes
# what a call means (arity checking still applies to the inner call). A
# name `_` that is assigned in the enclosing function is an ordinary
# variable and disables the desugar for that function.
-> placeholder_lambda_for_call(ctx, node)
  args = node.args
  if args == nil || args.size() == 0
    return nil
  if ctx[:var_types] != nil && ctx[:var_types]["_"] != nil
    return nil
  if ctx[:local_assignment_counts] != nil && ctx[:local_assignment_counts]["_"] != nil
    return nil
  names = []
  new_args = []
  i = 0
  nargs = args.size()
  while i < nargs
    a = args[i]
    if is_ast_node?(a) && ast_kind(a) == :var && a.name == "_"
      pname = "__pa" + (names.size() + 1).to_s()
      names.push(pname)
      new_args.push(Tungsten:AST:Var.new(pname))
    else
      new_args.push(a)
    i += 1
  if names.size() == 0
    return nil
  inner = Tungsten:AST:Call.new(node.receiver, node.name, new_args, node.block)
  Tungsten:AST:Block.new(names, [inner])
