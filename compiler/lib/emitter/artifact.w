# Emitter artifact orchestration — module and function rendering.

session_emitter = {setup: nil}

# Pure WIRE ops whose instructions need no runtime declarations, call-site
# recording, or cache dependency tracking during emit_artifact's prescan.
-> init_emitter_prescan_skip_kinds()
  tbl = Array.new(WIRE_KIND_MAX + 1)
  skip_ids = [
    WIRE_KIND_LOAD_I64, WIRE_KIND_STORE_I64, WIRE_KIND_BR, WIRE_KIND_COND_BR, WIRE_KIND_RET_I64,
    WIRE_KIND_RET_VOID, WIRE_KIND_ALLOCA_I64, WIRE_KIND_ICMP_I64, WIRE_KIND_ADD_I64, WIRE_KIND_SUB_I64,
    WIRE_KIND_TRUTHY_INLINE, WIRE_KIND_NANBOX_INT, WIRE_KIND_NANUNBOX_INT, WIRE_KIND_NANBOX_BOOL,
    WIRE_KIND_PHI_SSA, WIRE_KIND_SCOPE_PUSH, WIRE_KIND_SCOPE_POP, WIRE_KIND_LOAD_CLASS,
    WIRE_KIND_CLASS_STORE, WIRE_KIND_LOAD_GLOBAL, WIRE_KIND_STORE_GLOBAL, WIRE_KIND_LOAD_CVAR,
    WIRE_KIND_STORE_CVAR, WIRE_KIND_IVAR_GET_IDX, WIRE_KIND_IVAR_SET_IDX, WIRE_KIND_GEP_ARRAY,
    WIRE_KIND_ALLOCA_ARRAY, WIRE_KIND_PTR_TO_I64, WIRE_KIND_I64_TO_PTR, WIRE_KIND_LOAD_PTR,
    WIRE_KIND_STORE_PTR, WIRE_KIND_AND_I64, WIRE_KIND_OR_I64, WIRE_KIND_XOR_I64, WIRE_KIND_SHL_I64,
    WIRE_KIND_ASHR_I64, WIRE_KIND_LSHR_I64, WIRE_KIND_MUL_I64, WIRE_KIND_SDIV_I64, WIRE_KIND_UDIV_I64,
    WIRE_KIND_SREM_I64, WIRE_KIND_UREM_I64, WIRE_KIND_NOT_I1, WIRE_KIND_AND_I1, WIRE_KIND_OR_I1,
    WIRE_KIND_SELECT_I64, WIRE_KIND_ICMP_NE_ZERO, WIRE_KIND_ICMP_NE_I64, WIRE_KIND_ZEXT_I1_I64,
    WIRE_KIND_TRUNC_I64_I32, WIRE_KIND_PHI_I64, WIRE_KIND_PHI_I1, WIRE_KIND_UNREACHABLE,
    WIRE_KIND_RET_I32, WIRE_KIND_ARRAY_SIZE_RAW, WIRE_KIND_TA_SIZE_RAW, WIRE_KIND_TA_CAP_RAW,
    WIRE_KIND_LOAD_DOUBLE, WIRE_KIND_STORE_DOUBLE, WIRE_KIND_LOAD_FLOAT, WIRE_KIND_STORE_FLOAT,
    WIRE_KIND_NANBOX_FLOAT, WIRE_KIND_NANUNBOX_FLOAT, WIRE_KIND_NULL_PTR, WIRE_KIND_CONST_FLOAT,
    WIRE_KIND_FADD_F64, WIRE_KIND_FSUB_F64, WIRE_KIND_FMUL_F64, WIRE_KIND_FDIV_F64, WIRE_KIND_FREM_F64,
    WIRE_KIND_FCMP_F64, WIRE_KIND_SITOFP_I64_F64, WIRE_KIND_UITOFP_I64_F64,
    WIRE_KIND_LOAD_I128, WIRE_KIND_STORE_I128, WIRE_KIND_ICMP_I128,
    WIRE_KIND_ICMP_EQ_I32, WIRE_KIND_SWITCH_I64, WIRE_KIND_ZEXT_I32_I64,
    WIRE_KIND_ZEXT_I16_I64, WIRE_KIND_TRUNC_I64_I16, WIRE_KIND_SEXT_I64_I128, WIRE_KIND_ZEXT_I64_I128,
    WIRE_KIND_TRUNC_I128_I64, WIRE_KIND_CTPOP_I64, WIRE_KIND_CTTZ_I64
  ]
  i = 0
  while i < skip_ids.size()
    tbl[skip_ids[i]] = true
    i += 1
  tbl

emitter_prescan_skip_kinds = init_emitter_prescan_skip_kinds()

-> emit_artifact(mod, frame_pointers = false)
  emitter_last_artifact_state[:link_features] = nil
  emitter_last_artifact_state[:shard_plan] = nil
  is_runtime_slice = env("TUNGSTEN_RUNTIME_SLICE") == "1"
  emit_blockaddress_sites = (!is_runtime_slice && mod[:no_static_slab] == true && mod[:enhanced_stacktraces] != false) || env("TUNGSTEN_BLOCKADDRESS_CALLSITES") == "1"

  registers_trace_tables = mod[:enhanced_stacktraces] != false && !is_runtime_slice && !emit_blockaddress_sites

  # Per-module novec loop-metadata state MUST reset here: the container is
  # process-global and survives across compiles in compile-batch.
  novec_md_state[:kinds] = []
  novec_md_state[:refs] = {}
  mod[:parallel_function_emit_jobs] = nil

  datalayout = mod[:llvm_datalayout]
  triple = mod[:llvm_triple]

  header = "; Tungsten compiled module (WIRE pipeline)\n"
  if datalayout != ""
    header = header + "target datalayout = \"" + datalayout + "\"\n"
  if triple != ""
    header = header + "target triple = \"" + triple + "\"\n"
  header = header + "\n"

  # Build static slab and string WValue map before dependency collection so
  # runtime declarations match the path render_instruction will actually emit.
  slab_info = build_string_wvalues(mod[:strings], mod[:no_static_slab] == true)
  mod[:string_wvalues] = slab_info[:wvalues]

  # ccall foreign function declarations — collect all call_direct_i64 targets,
  # then declare any that aren't already in the runtime declarations or
  # defined as module functions.
  known_fns = {}
  is_macho = triple == nil || triple == "" || triple.index("apple") != nil || triple.index("darwin") != nil || triple.index("macosx") != nil
  # Collect all function names defined in this module
  fi = 0
  while fi < mod[:functions].size()
    known_fns[mod[:functions][fi][:name]] = true
    if mod[:functions][fi][:embedded_asm] != nil
      mod[:functions][fi][:is_macho] = is_macho
    fi += 1
  # Single fused pre-scan: verify WIRE direct-call contracts, collect foreign
  # declarations + used runtime functions, collect IC/call-site metadata +
  # per-function symbol bindings for emit-cache lookup, and record `.lchs` inline
  # method dispatches for link-feature gating.
  wire_contracts = {}
  collect_sites = mod[:enhanced_stacktraces] != false
  cs_sites = []
  cs_files = {}
  cs_file_list = []
  saw_lchs_mcall = false
  lchs_mcall_lit = inline_name_text("lchs")
  ccall_needed = {}
  used_runtime_fns = {}
  need_bigint_addsub_fast = false
  need_value_release_loop_fast = false
  max_ascope_slots = 0
  max_ewscope_sites = 0
  uses_g_ast_store = false
  uses_g_wire_arena = false
  ic_count = 0
  nfns_pre = mod[:functions].size()
  function_emit_cache_enabled = !is_runtime_slice && env("TUNGSTEN_FUNCTION_EMIT_CACHE") != "0" && !emit_blockaddress_sites && mod[:preserve_debug_frames] != true && mod[:incremental_core_cache_key] != nil
  prescanned_layouts = Array.new(nfns_pre)
  # Verbatim `ll <<~IR` bodies, concatenated: their `@name(` call targets are
  # invisible to the instruction scan below (see embedded_ir_calls?).
  embedded_ir_text = StringBuffer(256)
  if session_emitter[:setup] != nil
    embedded_ir_text << session_emitter[:setup]
    ccall_needed["w_jit_load_object"] = 2
  fi = 0
  while fi < nfns_pre
    wfunc = mod[:functions][fi]
    wfunc_orig_name = wfunc[:original_name]
    if wfunc_orig_name == nil
      wfunc_orig_name = wfunc[:name]
    wfunc_path = wfunc[:source_path]
    if wfunc_path == nil
      wfunc_path = "<unknown>"
    if wfunc[:embedded_ll] != nil
      embedded_ir_text << wfunc[:embedded_ll]
    if registers_trace_tables && wfunc[:name] == "main"
      wfunc[:registers_trace_tables] = true
    wfunc_check_contract = wfunc[:incremental_core_frozen] != true
    layout_buf = nil
    bi = 0
    wblocks = wfunc[:blocks]
    nwblocks = wblocks.size()
    while bi < nwblocks
      blk = wblocks[bi]
      instrs = blk[:instructions]
      ninstrs_b = instrs.size()
      ii = 0
      while ii < ninstrs_b
        inst = instrs[ii]
        kid = ccall_nobox("w_wire_kind_extern", inst) ## i64
        if kid > 0 && kid <= WIRE_KIND_MAX && emitter_prescan_skip_kinds[kid] == true
          ii += 1
          next
        # Assign only live sites, after reachability pruning and before
        # recording the exact bindings in the function emit cache. A
        # guarded string parse retains the normal two-way object fallback.
        if kid == WIRE_KIND_CALL_METHOD_I64
          margs = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_ARGS)
          margc = margs != nil ? wire_sequence_size(margs) : 0
          fb_fn = fast_builtin_runtime_fn(inst, margc)
          paired = margc <= 3 && (fb_fn == nil || fb_fn == "__w_fast_to_i") && !sym_idx_get_call?(inst) && !sym_idx_set_call?(inst)
          wire_set(inst, :ic_id, ic_count)
          ic_count += paired ? 2 : 1
        if function_emit_cache_enabled
          layout_buf = function_emit_cache_record(layout_buf, inst, kid)
        if kid == WIRE_KIND_CALL_DIRECT_I64
          if wfunc_check_contract
            wire_contract_error = check_wire_inst_call_contract(mod, wire_contracts, wfunc_orig_name, inst)
            if wire_contract_error != nil
              << "error: " + wire_contract_error
              exit(1)
          if collect_sites && emit_blockaddress_sites
            record_call_site_for_inst(inst, wfunc[:name], wfunc_path, cs_sites, cs_files, cs_file_list, emit_blockaddress_sites)
          iname = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_I64_NAME)
          if iname != nil
            used_runtime_fns[iname] = true
            if iname == "w_bigint_add_mut" || iname == "w_bigint_sub_mut"
              need_bigint_addsub_fast = true
            if iname == "w_node_field_store"
              used_runtime_fns["w_ast_freeze_if_array"] = true
              iargs = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_I64_ARGS)
              if wire_sequence_size(iargs) >= 2 && wire_sequence_get(iargs, 1)[0] != "%"
                uses_g_ast_store = true
            elsif iname == "w_node_field_load"
              iargs = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_I64_ARGS)
              if wire_sequence_size(iargs) >= 2 && wire_sequence_get(iargs, 1)[0] != "%"
                uses_g_ast_store = true
            elsif iname == "w_wire_slot_load"
              iargs = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_I64_ARGS)
              if wire_sequence_size(iargs) >= 2 && wire_sequence_get(iargs, 1)[0] != "%"
                uses_g_wire_arena = true
            if !known_fns.has_key?(iname) && !ccall_needed.has_key?(iname)
              ccall_needed[iname] = wire_sequence_size(ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_I64_ARGS))
          ii += 1
          next
        if kid == WIRE_KIND_CALL_METHOD_I64
          if collect_sites
            record_call_site_for_inst(inst, wfunc[:name], wfunc_path, cs_sites, cs_files, cs_file_list, emit_blockaddress_sites, paired)
          if !saw_lchs_mcall && ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_METHOD_NAME_VAL) == lchs_mcall_lit
            saw_lchs_mcall = true
          if fb_fn != nil
            used_runtime_fns[fb_fn] = true
          elsif margc == 0
            used_runtime_fns["w_method_call_pic_0"] = true
          elsif sym_idx_get_call?(inst)
            used_runtime_fns["w_fast_sym_get"] = true
          elsif sym_idx_set_call?(inst)
            used_runtime_fns["w_fast_sym_set"] = true
          elsif scalar_source_one_call?(inst)
            used_runtime_fns["w_method_call_pic_1"] = true
          elsif scalar_source_two_call?(inst)
            used_runtime_fns["w_method_call_pic_2"] = true
          elsif margc == 1
            used_runtime_fns["w_method_call_pic_1_any"] = true
          elsif margc == 2
            used_runtime_fns["w_method_call_pic_2_any"] = true
          elsif margc == 3
            used_runtime_fns["w_method_call_pic_3_any"] = true
          else
            used_runtime_fns["w_method_call_cached"] = true
          if ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_DEVIRT_FN) != nil
            used_runtime_fns["__w_guard_class"] = true
          if ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_METHOD_I64_CONSTRUCT_FN) != nil
            used_runtime_fns[wire_get(inst, :construct_recycle) == true ? "w_object_recycle_or_new" : "w_object_new"] = true
          ii += 1
          next
        if kid == WIRE_KIND_CALL_DIRECT_VOID
          if wfunc_check_contract
            wire_contract_error = check_wire_inst_call_contract(mod, wire_contracts, wfunc_orig_name, inst)
            if wire_contract_error != nil
              << "error: " + wire_contract_error
              exit(1)
          if collect_sites && emit_blockaddress_sites
            record_call_site_for_inst(inst, wfunc[:name], wfunc_path, cs_sites, cs_files, cs_file_list, emit_blockaddress_sites)
          iname = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_VOID_NAME)
          if iname != nil
            used_runtime_fns[iname] = true
            if iname == "w_value_release_loop"
              need_value_release_loop_fast = true
          ii += 1
          next
        if kid == WIRE_KIND_CALL_LOC_SET_COL
          used_runtime_fns["__w_loc_set_col"] = true
          ii += 1
          next
        if kid == WIRE_KIND_STRING_I64
          used_runtime_fns["w_string"] = true
          ii += 1
          next
        if kid == WIRE_KIND_SYMBOL_I64
          used_runtime_fns["w_string"] = true
          used_runtime_fns["w_str_to_sym"] = true
          ii += 1
          next
        if kid == WIRE_KIND_FREE_VALUE
          used_runtime_fns["w_value_free"] = true
          ii += 1
          next
        if kid == WIRE_KIND_CLOSURE_NEW
          used_runtime_fns["w_closure_new_a"] = true
          ii += 1
          next
        if kid == WIRE_KIND_PUTS_I64
          used_runtime_fns["w_puts"] = true
          ii += 1
          next
        if kid == WIRE_KIND_PRINT_I64
          used_runtime_fns["w_print"] = true
          ii += 1
          next
        if kid == WIRE_KIND_SLAB_ALLOC_INIT
          uses_g_ast_store = true
          used_runtime_fns["w_node_alloc"] = true
          used_runtime_fns["w_ast_freeze_if_array"] = true
          ii += 1
          next
        if wfunc_check_contract && (kid == WIRE_KIND_CALL_DIRECT_I128 || kid == WIRE_KIND_CALL_DIRECT_PTR || kid == WIRE_KIND_CALL_DIRECT_I64_PTR1 || kid == WIRE_KIND_CALL_DIRECT_VOID_PTR1)
          wire_contract_error = check_wire_inst_call_contract(mod, wire_contracts, wfunc_orig_name, inst)
          if wire_contract_error != nil
            << "error: " + wire_contract_error
            exit(1)
        if kid == WIRE_KIND_TYPED_ARRAY_GET_INLINE || kid == WIRE_KIND_TYPED_ARRAY_SET_INLINE || kid == WIRE_KIND_TYPED_ARRAY_COMPOUND_OP_INLINE || kid == WIRE_KIND_TYPED_ARRAY_LOAD_U64 || kid == WIRE_KIND_TYPED_ARRAY_STORE_U64
          ascope = wire_get(inst, :ascope)
          if ascope != nil && ascope + 1 > max_ascope_slots
            max_ascope_slots = ascope + 1
        elsif kid == WIRE_KIND_LOAD_F64_AT || kid == WIRE_KIND_STORE_F64_AT || kid == WIRE_KIND_LOAD_F32_AT || kid == WIRE_KIND_STORE_F32_AT || kid == WIRE_KIND_LOAD_I64_AT || kid == WIRE_KIND_LOAD_INT_AT || kid == WIRE_KIND_STORE_INT_AT
          ewscope = wire_get(inst, :ewscope)
          if ewscope != nil && ewscope + 1 > max_ewscope_sites
            max_ewscope_sites = ewscope + 1
        elsif kid == WIRE_KIND_CALL_NUM_TO_F64 && !ccall_needed.has_key?("__w_num_to_f64_fast")
          ccall_needed["__w_num_to_f64_fast"] = 1
        fns = runtime_fns_for_inst(inst, mod[:string_wvalues])
        if fns != nil
          ri = 0
          while ri < fns.size()
            used_runtime_fns[fns[ri]] = true
            ri += 1
        ii += 1
      bi += 1
    prescanned_layouts[fi] = layout_buf != nil ? layout_buf.to_s() : ""
    # Heap capture cells are materialized at render time (entry-block slot
    # emission), not as WIRE instructions, so the scan above cannot see them.
    if wfunc[:heap_slot_names] != nil
      used_runtime_fns["w_closure_cell_new"] = true
    fi += 1
  globals_out = StringBuffer(4096)

  # Immutable BigInt source literals publish into one process-lifetime slot
  # apiece.  The zero sentinel is W_NIL and cannot be a lowered over-i64
  # literal; the C runtime performs the atomic first-use publication.
  bigint_literal_count = mod[:next_bigint_literal]
  if bigint_literal_count != nil && bigint_literal_count > 0
    bli = 0
    while bli < bigint_literal_count
      globals_out << "@.bigint.literal."
      globals_out << bli.to_s()
      globals_out << " = internal global i64 0, align 8\n"
      bli += 1
    globals_out << "\n"

  # Memo table globals, in first-use order (hash insertion order).
  memo_tables = mod[:fn_memo_tables]
  if memo_tables != nil
    memo_keys = mod[:used_memo_tables]
    if memo_keys == nil
      memo_keys = memo_tables
    memo_keys = memo_keys.keys()
    emitted_memo_globals = {}
    emitted_memo_global_count = 0
    mk = 0
    while mk < memo_keys.size()
      global_name = memo_tables[memo_keys[mk]]
      if global_name != nil && emitted_memo_globals[global_name] != true
        emitted_memo_globals[global_name] = true
        emitted_memo_global_count += 1
        globals_out << "@"
        globals_out << global_name
        globals_out << " = internal global ptr null\n"
      mk += 1
    if emitted_memo_global_count > 0
      globals_out << "\n"

  # Class globals
  classes = mod[:known_classes]
  if classes != nil
    class_keys = classes.keys()
    ck = 0
    while ck < class_keys.size()
      globals_out << "@class."
      globals_out << llvm_safe_name(class_keys[ck].gsub(":", "__"))
      globals_out << " = internal global i64 0\n"
      ck += 1
    if class_keys.size() > 0
      globals_out << "\n"

  # Top-level variable globals
  #
  # A var declared `NAME = INT_LIT ## i64` with a single top-level
  # assignment is emitted as `internal constant i64 N`. The store at
  # module-init time was skipped in lowering, and every `load i64, ptr
  # @global.NAME` folds to the literal during LLVM optimization.
  # Linux cannot validate arbitrary data-section words as heap allocations
  # when GC is enabled late. Give the runtime only boxed program slots.
  linux_roots = nil
  if !is_runtime_slice && known_fns["main"] == true && triple != nil && triple.index("linux") != nil
    linux_roots = []
  tlv = mod[:top_level_vars]
  if tlv != nil
    const_values = mod[:top_level_const_values]
    if const_values == nil
      const_values = {}
    var_types = mod[:top_level_var_types]
    if var_types == nil
      var_types = {}
    tlv_keys = tlv.keys()
    ti = 0
    while ti < tlv_keys.size()
      nm = tlv_keys[ti]
      globals_out << "@global."
      globals_out << llvm_safe_name(nm)
      cv = const_values[nm]
      if cv != nil
        globals_out << " = internal constant i64 "
        # llvm_wvalue_literal formats as `u0xHEX16`, which LLVM accepts
        # for global initializers and avoids signed-overflow issues for
        # values > 2^63 (e.g. AST_NIL = u0xFFFE60CC00000000).
        globals_out << llvm_wvalue_literal(cv)
        globals_out << "\n"
      else
        # Match the storage width to the var's machine type. u128/i128
        # vars (`## u128` / `## i128` annotation) need an i128 global;
        # otherwise stores from i128 arithmetic produce IR with a type
        # mismatch (store i64 %iN where %iN is i128).
        gty = "i64"
        vt = var_types[nm]
        if linux_roots != nil && vt == nil
          linux_roots.push("ptr @global." + llvm_safe_name(nm))
        if vt == :i128 || vt == :u128
          gty = "i128"
        globals_out << " = internal global "
        globals_out << gty
        # A statically diagnosed method must stay quiet at runtime, even
        # when the same program also calls it through a dynamic receiver.
        warning = mod[:deprecation_flags] == nil ? nil : mod[:deprecation_flags][nm]
        if warning != nil && mod[:deprecation_warnings][warning] == true
          globals_out << " 1\n"
        else
          globals_out << " 0\n"
      ti += 1
    if tlv_keys.size() > 0
      globals_out << "\n"

  # Class variable globals. The cvar key is `ClassName.var_name`;
  # when the class is namespace-qualified (e.g. `Tungsten:Carbide:
  # Application`), the colons would land in the LLVM identifier
  # name, which is illegal. Mangle `:` → `__` to match the class-
  # global mangling above. Sorted: a lowered-Core cache hit registers
  # Core's keys up front instead of in lowering order, and both must emit
  # the same module.
  cvg = mod[:cvar_globals]
  if cvg != nil
    cvg_keys = cvg.keys().sort()
    ci = 0
    while ci < cvg_keys.size()
      cvar_name = llvm_safe_name(cvg_keys[ci].gsub(":", "__"))
      globals_out << "@cvar."
      globals_out << cvar_name
      globals_out << (is_runtime_slice ? runtime_word_value(cvar_name) : " = internal global i64 0\n")
      linux_roots.push("ptr @cvar." + cvar_name) if linux_roots != nil
      ci += 1
    if cvg_keys.size() > 0
      globals_out << "\n"

  if linux_roots != nil && linux_roots.size() > 0
    linux_roots.push("ptr null")
    globals_out << "@__w_program_slots = internal constant \["
    globals_out << linux_roots.size().to_s()
    globals_out << " x ptr\] \["
    globals_out << linux_roots.join(", ")
    globals_out << "\], align 8\n"
    globals_out << "@g_gc_program_slots = hidden global ptr @__w_program_slots, align 8\n"

  # Each scalar method PIC has two adjacent 24-byte ways. Keep these thread-local so
  # multi-threaded polymorphic dispatch never suffers ABA or cache-line
  # contention across worker threads.
  # A go body can suspend indirectly through any callee. Keep the ordinary
  # LICM path for programs without tasks. Include this choice in both
  # function cache keys, including frozen library and Core functions.
  worker_tls = used_runtime_fns["w_goroutine_spawn"] == true || used_runtime_fns["w_scheduler_start"] == true
  emitter_direct_export_state[:worker_tls] = worker_tls
  if ic_count > 0 || (worker_tls && mod[:reuse_sites] != nil && mod[:reuse_sites].size() > 0)
    used_runtime_fns["llvm.threadlocal.address.p0"] = true
  if ic_count > 0
    globals_out << "@.ic = internal thread_local global \["
    globals_out << ic_count.to_s()
    globals_out << " x \[24 x i8]] zeroinitializer, align 8\n\n"

  # Compile-time SmallArray constants. Each
  # entry is a private LLVM constant matching the WSmallArray header
  # layout (ebits, size) followed by inline byte slots. Subtag is
  # W_SUBTAG_SMALL_ARRAY=9, so the load site OR's 9 into the ptrtoint
  # to produce a boxed WValue. align 16 keeps the low nibble clear so
  # the OR can serve as the boxing operation.
  sa_consts = mod[:small_array_consts]
  if sa_consts != nil && sa_consts.size() > 0
    sci = 0
    while sci < sa_consts.size()
      c = sa_consts[sci]
      total = 2 + c[:size]
      globals_out << c[:name]
      globals_out << " = private constant \["
      globals_out << total.to_s()
      globals_out << " x i8] c\""
      append_llvm_hex_byte(globals_out, c[:ebits])     # ebits (e.g. 8)
      append_llvm_hex_byte(globals_out, c[:size])      # element count
      bi = 0
      while bi < c[:bytes].size()
        append_llvm_hex_byte(globals_out, c[:bytes][bi])
        bi += 1
      globals_out << "\", align 16\n"
      sci += 1
    globals_out << "\n"

  # Call-site reuse allocation slots — thread-local, one per site.
  # Each slot caches the per-thread allocation; first call populates it,
  # subsequent calls on the same thread reuse and reset.
  rsites = mod[:reuse_sites]
  if rsites != nil && rsites.size() > 0
    ri = 0
    while ri < rsites.size()
      globals_out << "@"
      globals_out << rsites[ri]
      globals_out << " = internal thread_local global i64 0, align 8\n"
      ri += 1
    globals_out << "\n"

  used_ptr_ids = {}
  attr_groups = {ids: {}, texts: []}
  apply_fastcc_plan(mod)
  if is_runtime_slice
    rsi = 0
    while rsi < mod[:functions].size()
      rsf = mod[:functions][rsi]
      if rsf[:name] == "main"
        rsf[:name] = "__w_rt_slice_unused_main"
      rsf[:llvm_internal] = true
      rsi += 1
  direct_export_map = {}
  dxi = 0
  while dxi < mod[:functions].size()
    dxf = mod[:functions][dxi]
    dxsym = dxf[:export_symbol]
    if dxsym != nil && dxsym != "" && (dxf[:call_conv] == nil || dxf[:call_conv] == "") && (dxf[:return_type] == nil || dxf[:return_type] == "i64") && dxf[:llvm_param_types] == nil
      dxabi = dxf[:export_abi]
      dx_all_i64 = false
      if dxabi == nil || dxabi == "" || dxabi == "i64"
        dx_all_i64 = true
      else
        dxlp = dxabi.index("(")
        dxrp = dxabi.index(")")
        if dxlp != nil && dxrp != nil && dxrp > dxlp && dxabi.slice(0, dxlp).strip() == "i64"
          dxinner = dxabi.slice(dxlp + 1, dxrp - dxlp - 1).strip()
          dx_all_i64 = true
          if dxinner != ""
            dxparts = dxinner.split(",")
            dxpi = 0
            while dxpi < dxparts.size()
              if dxparts[dxpi].strip() != "i64"
                dx_all_i64 = false
              dxpi += 1
      if dx_all_i64
        dxarity = dxf[:params] != nil ? dxf[:params].size() : 0
        direct_export_map[dxsym] = {fn_name: dxf[:name], arity: dxarity}
    dxi += 1
  emitter_direct_export_state[:map] = direct_export_map.size() > 0 ? direct_export_map : nil
  function_emit_hits_start = function_emit_cache_state[:hits]
  function_emit_misses_start = function_emit_cache_state[:misses]
  function_emit_bypasses_start = function_emit_cache_state[:bypasses]
  # Cached rendered bodies are valid whenever blockaddress call-site tables and
  # explicit debug-frame attributes are inactive.
  function_emit_cache_enabled = function_emit_cache_enabled && direct_export_map.size() == 0
  arm64_target = emit_target_is_arm64(mod)
  windows_target = emit_target_is_windows(mod)

  # Function-level float fast-math flag string from math_mode.
  # :fast   → "fast " (all fast-math: reassoc, nnan, ninf, nsz, arcp, afn, contract)
  # :precise (default) → "" (lowering emits llvm.fmuladd.f64 for a*b+c peephole;
  #            no blanket contract flag — matches C -ffp-contract=on semantics)
  # :strict → "" (bare IEEE 754; no peephole FMA either)
  # Per-instruction :fp_flags in the instruction hash overrides this for
  # @fastmath / @strictmath block scopes.
  fp_flags = ""
  if mod[:math_mode] == :fast
    fp_flags = "fast "
  function_emit_cache_bucket_value = nil
  function_emit_library_cache_bucket_value = nil
  if function_emit_cache_enabled
    function_emit_cache_bucket_value = function_emit_cache_bucket(mod, frame_pointers, mod[:llvm_fn_attrs], arm64_target, windows_target, mod[:preserve_debug_frames] == true, fp_flags, emit_blockaddress_sites)
    function_emit_library_cache_bucket_value = function_emit_library_cache_bucket(mod, frame_pointers, mod[:llvm_fn_attrs], arm64_target, windows_target, mod[:preserve_debug_frames] == true, fp_flags, emit_blockaddress_sites)

  nfns_emit = mod[:functions].size()
  rendered_fn_texts = Array.new(nfns_emit)
  base_attr_text = function_attr_text(frame_pointers, mod[:llvm_fn_attrs], mod[:preserve_debug_frames] == true)
  helper_attr_text = function_attr_text(frame_pointers, mod[:llvm_fn_attrs], false)
  function_attr_group_id(attr_groups, base_attr_text)
  helper_attr_id = function_attr_group_id(attr_groups, helper_attr_text)
  if function_emit_cache_bucket_value != nil
    work_fns = []
    work_indices = []
    work_buckets = []
    layouts = Array.new(nfns_emit)
    i = 0
    while i < nfns_emit
      f_cur = mod[:functions][i]
      f_cur[:fp_flags] = fp_flags
      selected_emit_bucket = function_emit_cache_select_bucket(f_cur, function_emit_cache_bucket_value, function_emit_library_cache_bucket_value)
      if selected_emit_bucket != nil
        if f_cur[:embedded_ll] == nil && f_cur[:embedded_asm] == nil
          function_attr_group_id(attr_groups, base_attr_text)
        layout = prescanned_layouts[i]
        layouts[i] = layout
        cached_entry = selected_emit_bucket[:functions][f_cur[:name]]
        if cached_entry != nil && cached_entry[:name] == f_cur[:name] && cached_entry[:layout] == layout
          function_emit_cache_merge_ptr_ids(used_ptr_ids, cached_entry[:ptr_ids])
          function_emit_cache_state[:hits] = function_emit_cache_state[:hits] + 1
          rendered_fn_texts[i] = cached_entry[:text]
        elsif function_emit_cache_safe?(f_cur)
          work_fns.push(f_cur)
          work_indices.push(i)
          work_buckets.push(selected_emit_bucket)
        else
          work_fns.push(f_cur)
          work_indices.push(i)
          work_buckets.push(nil)
      else
        work_fns.push(f_cur)
        work_indices.push(i)
        work_buckets.push(nil)
      i += 1
    parallel_function_jobs = emitter_parallel_job_count_for_work(work_fns.size())
    if parallel_function_jobs > 1
      emitter_prepare_parallel_metadata(work_fns, fp_flags, attr_groups, base_attr_text)
      parallel_rendered = emitter_render_functions_parallel(work_fns, mod[:string_wvalues], slab_info, frame_pointers, mod[:llvm_fn_attrs], attr_groups, arm64_target, windows_target, mod[:preserve_debug_frames] == true, parallel_function_jobs, emit_blockaddress_sites)
      wi = 0
      while wi < work_fns.size()
        orig_i = work_indices[wi]
        txt = parallel_rendered[:texts][wi]
        pids = parallel_rendered[:ptr_ids][wi]
        rendered_fn_texts[orig_i] = txt
        function_emit_cache_merge_ptr_ids(used_ptr_ids, pids)
        wb = work_buckets[wi]
        if wb != nil
          wb[:functions][work_fns[wi][:name]] = {name: work_fns[wi][:name], text: txt, ptr_ids: pids, layout: layouts[orig_i]}
          wb[:dirty] = true
          function_emit_cache_state[:misses] = function_emit_cache_state[:misses] + 1
        else
          function_emit_cache_state[:bypasses] = function_emit_cache_state[:bypasses] + 1
        wi += 1
      mod[:parallel_function_emit_jobs] = parallel_function_jobs
    else
      wi = 0
      while wi < work_fns.size()
        orig_i = work_indices[wi]
        wf = work_fns[wi]
        wb = work_buckets[wi]
        if wb != nil
          local_ptr_ids = {}
          txt = emit_function(wf, mod[:string_wvalues], slab_info, local_ptr_ids, frame_pointers, mod[:llvm_fn_attrs], attr_groups, arm64_target, windows_target, mod[:preserve_debug_frames] == true, emit_blockaddress_sites)
          pids = local_ptr_ids.keys()
          function_emit_cache_merge_ptr_ids(used_ptr_ids, pids)
          wb[:functions][wf[:name]] = {name: wf[:name], text: txt, ptr_ids: pids, layout: layouts[orig_i]}
          wb[:dirty] = true
          function_emit_cache_state[:misses] = function_emit_cache_state[:misses] + 1
          rendered_fn_texts[orig_i] = txt
        else
          function_emit_cache_state[:bypasses] = function_emit_cache_state[:bypasses] + 1
          rendered_fn_texts[orig_i] = emit_function(wf, mod[:string_wvalues], slab_info, used_ptr_ids, frame_pointers, mod[:llvm_fn_attrs], attr_groups, arm64_target, windows_target, mod[:preserve_debug_frames] == true, emit_blockaddress_sites)
        wi += 1
  else
    parallel_function_jobs = emitter_parallel_job_count(mod, nil)
    if parallel_function_jobs > 1
      emitter_prepare_parallel_metadata(mod[:functions], fp_flags, attr_groups, base_attr_text)
      parallel_rendered = emitter_render_functions_parallel(mod[:functions], mod[:string_wvalues], slab_info, frame_pointers, mod[:llvm_fn_attrs], attr_groups, arm64_target, windows_target, mod[:preserve_debug_frames] == true, parallel_function_jobs, emit_blockaddress_sites)
      i = 0
      while i < parallel_rendered[:texts].size()
        rendered_fn_texts[i] = parallel_rendered[:texts][i]
        function_emit_cache_merge_ptr_ids(used_ptr_ids, parallel_rendered[:ptr_ids][i])
        i += 1
      function_emit_cache_state[:bypasses] = function_emit_cache_state[:bypasses] + nfns_emit
      mod[:parallel_function_emit_jobs] = parallel_function_jobs
    else
      i = 0
      while i < nfns_emit
        mod[:functions][i][:fp_flags] = fp_flags
        function_emit_cache_state[:bypasses] = function_emit_cache_state[:bypasses] + 1
        rendered_fn_texts[i] = emit_function(mod[:functions][i], mod[:string_wvalues], slab_info, used_ptr_ids, frame_pointers, mod[:llvm_fn_attrs], attr_groups, arm64_target, windows_target, mod[:preserve_debug_frames] == true, emit_blockaddress_sites)
        i += 1
  emitter_direct_export_state[:map] = nil
  emitter_direct_export_state[:worker_tls] = false
  total_fn_bytes = 4096
  i = 0
  while i < nfns_emit
    rtxt = rendered_fn_texts[i]
    if rtxt != nil
      total_fn_bytes += rtxt.size() + 1
    i += 1
  fn_out = StringBuffer(total_fn_bytes)
  i = 0
  while i < nfns_emit
    fn_out << rendered_fn_texts[i]
    fn_out << "\n"
    i += 1
  body_fn_out = fn_out
  seams_out = StringBuffer(1024)
  fn_out = seams_out
  function_emit_cache_publish(function_emit_cache_bucket_value)
  function_emit_cache_publish(function_emit_library_cache_bucket_value)
  mod[:function_emit_cache_hits] = function_emit_cache_state[:hits] - function_emit_hits_start
  mod[:function_emit_cache_misses] = function_emit_cache_state[:misses] - function_emit_misses_start
  mod[:function_emit_cache_bypasses] = function_emit_cache_state[:bypasses] - function_emit_bypasses_start
  if function_emit_cache_bucket_value != nil
    mod[:function_emit_disk_cache_status] = function_emit_cache_bucket_value[:persistent_status]
  if function_emit_library_cache_bucket_value != nil
    mod[:function_emit_library_disk_cache_status] = function_emit_library_cache_bucket_value[:persistent_status]

  # Source-routed operator export: wrap the selected content-hash-renamed
  # source body in a STRONG stable-named symbol. The runtime declares the same
  # symbol WEAK with the C kernel as its bootstrap default, so strong-over-weak
  # link resolution selects source and remains transparent to whole-program
  # LTO. A genuinely reopened plain operator wins for its BigInt receiver,
  # exactly as it does in the method table. Complete bitwise arithmetic for
  # the remaining domain uses the reserved raw support helpers below rather
  # than the shape-limited class workers.
  big_op_wrappers = {"+" => "__w_bigint_plus_src", "-" => "__w_bigint_minus_src", "*" => "__w_bigint_times_src", "&" => "__w_bigint_and_src", "|" => "__w_bigint_or_src", "^" => "__w_bigint_xor_src", "/" => "__w_bigint_div_src", "%" => "__w_bigint_mod_src", "<<" => "__w_bigint_shl_src", ">>" => "__w_bigint_shr_src"}
  # B2: the seam target per op, in preference order —
  #   1. the LAST plain-named body (source_method exactly the public operator,
  #      not the synthesized dispatcher): core itself has no such
  #      body, so one existing means a program REOPENED the operator, and
  #      it must win the seam for a BigInt left-hand receiver exactly as it
  #      wins the method table;
  #   2. for &, |, and ^, the complete reserved raw helper;
  #   3. for the remaining ops, the typed overload worker: the fast body
  #      behind the dispatcher gate. The seam binds it DIRECTLY —
  #      bigint_src_shape already proved both operands, so routing
  #      through the dispatcher would re-test what the arm knows.
  # The dispatcher itself is never wrapped (fn[:overload_dispatcher]).
  big_op_worker_names = {"+__ovl_BigInt" => "+", "-__ovl_BigInt" => "-", "*__ovl_BigInt" => "*", "&__ovl_BigInt" => "&", "|__ovl_BigInt" => "|", "^__ovl_BigInt" => "^", "/__ovl_BigInt" => "/", "%__ovl_BigInt" => "%", "<<__ovl_Int" => "<<", ">>__ovl_Int" => ">>"}

  # Full bitwise arithmetic is supplied by root-injected raw-ABI helpers. The
  # names are reserved so application code cannot silently replace support or
  # leave two ambiguous definitions. Validate all three before choosing seam
  # targets: every helper takes two raw i64 WValue bit patterns and returns one
  # raw i64 WValue bit pattern.
  bitwise_raw_helper_ops = {"__bigint_and_raw" => "&", "__bigint_or_raw" => "|", "__bigint_xor_raw" => "^"}
  bitwise_raw_helper_names = {"&" => "__bigint_and_raw", "|" => "__bigint_or_raw", "^" => "__bigint_xor_raw"}
  bitwise_raw_fns = {}
  bitwise_raw_matches = {}
  bitwise_raw_complete = true
  brfi = 0
  while brfi < mod[:functions].size()
    brff = mod[:functions][brfi]
    if brff[:source_class] == nil
      brop = bitwise_raw_helper_ops[brff[:source_method]]
      if brop != nil
        brcount = bitwise_raw_matches[brop]
        if brcount == nil
          brcount = 0
        bitwise_raw_matches[brop] = brcount + 1
        bitwise_raw_fns[brop] = brff
    brfi += 1
  bitwise_bop_keys = ["&", "|", "^"]
  brki = 0
  while brki < bitwise_bop_keys.size()
    brop = bitwise_bop_keys[brki]
    brki += 1
    brname = bitwise_raw_helper_names[brop]
    brmatches = bitwise_raw_matches[brop]
    if brmatches != nil && brmatches > 1
      << "error: " + brname + " is reserved for native BigInt bitwise support"
      exit(1)
    brfn = bitwise_raw_fns[brop]
    if mod[:require_bigint_bitwise_src] == true && brfn == nil
      brmissing = "error: required native BigInt bitwise helper " + brname
      brmissing = brmissing + " is missing; " + big_op_wrappers[brop]
      << brmissing + " would bind the weak C bootstrap default"
      exit(1)
    if brfn == nil
      bitwise_raw_complete = false
    if brfn != nil
      br_signature_ok = brfn[:source_kind] == :fn_def
      br_signature_ok = br_signature_ok && brfn[:raw_i64_signature] == true
      br_signature_ok = br_signature_ok && brfn[:raw_return_type] == :i64
      br_signature_ok = br_signature_ok && brfn[:params] != nil
      if br_signature_ok
        br_signature_ok = brfn[:params].size() == 2
      if !br_signature_ok
        << "error: invalid reserved native BigInt bitwise helper " + brname
        exit(1)

  # Consumed compound assignment has a distinct ABI: the source helper may
  # trade the dead receiver's storage for the result, while the stable public
  # seam uses preserve_mostcc. Compound assignment is language-defined rather
  # than overload dispatch, so no class worker/reopen can replace these three
  # reserved helpers.
  bitwise_mut_raw_helper_ops = {"__bigint_and_mut_raw" => "&", "__bigint_or_mut_raw" => "|", "__bigint_xor_mut_raw" => "^"}
  bitwise_mut_raw_helper_names = {"&" => "__bigint_and_mut_raw", "|" => "__bigint_or_mut_raw", "^" => "__bigint_xor_mut_raw"}
  bitwise_mut_wrappers = {"&" => "__w_bigint_and_mut_src", "|" => "__w_bigint_or_mut_src", "^" => "__w_bigint_xor_mut_src"}
  bitwise_mut_raw_fns = {}
  bitwise_mut_raw_matches = {}
  bmfi = 0
  while bmfi < mod[:functions].size()
    bmff = mod[:functions][bmfi]
    if bmff[:source_class] == nil
      bmop = bitwise_mut_raw_helper_ops[bmff[:source_method]]
      if bmop != nil
        bmcount = bitwise_mut_raw_matches[bmop]
        if bmcount == nil
          bmcount = 0
        bitwise_mut_raw_matches[bmop] = bmcount + 1
        bitwise_mut_raw_fns[bmop] = bmff
    bmfi += 1
  bmki = 0
  while bmki < bitwise_bop_keys.size()
    bmop = bitwise_bop_keys[bmki]
    bmki += 1
    bmname = bitwise_mut_raw_helper_names[bmop]
    bmmatches = bitwise_mut_raw_matches[bmop]
    if bmmatches != nil && bmmatches > 1
      << "error: " + bmname + " is reserved for native consumed BigInt bitwise support"
      exit(1)
    bmfn = bitwise_mut_raw_fns[bmop]
    if mod[:require_bigint_bitwise_mut_src] == true && bmfn == nil
      bmmissing = "error: required native consumed BigInt bitwise helper " + bmname
      bmmissing = bmmissing + " is missing; " + bitwise_mut_wrappers[bmop]
      << bmmissing + " would bind the weak C bootstrap default"
      exit(1)
    if bmfn != nil
      bm_signature_ok = bmfn[:source_kind] == :fn_def
      bm_signature_ok = bm_signature_ok && bmfn[:raw_i64_signature] == true
      bm_signature_ok = bm_signature_ok && bmfn[:raw_return_type] == :i64
      bm_signature_ok = bm_signature_ok && bmfn[:params] != nil
      if bm_signature_ok
        bm_signature_ok = bmfn[:params].size() == 2
      if !bm_signature_ok
        << "error: invalid reserved native consumed BigInt bitwise helper " + bmname
        exit(1)

  # WebAssembly has no varargs-tolerant C ABI, so clang mangles a two-argument
  # C `main` to `__main_argc_argv` and wasi-libc's crt1 calls that name. Give
  # the module entry the same public spelling on wasm targets.
  if emit_target_is_wasm(mod)
    fn_out << "define i32 @__main_argc_argv(i32 %argc, ptr %argv) nounwind {\n"
    fn_out << "  %r = call i32 @main(i32 %argc, ptr %argv)\n"
    fn_out << "  ret i32 %r\n"
    fn_out << "}\n\n"

  # A strong marker distinguishes the complete immutable raw-helper family
  # from older binaries whose same-named operator seams wrapped only partial
  # class workers. Consumed seams fail closed independently above.
  if bitwise_raw_complete
    fn_out << "define i64 @__w_bigint_bitwise_source_complete() nounwind {\n"
    fn_out << "  ret i64 1\n"
    fn_out << "}\n\n"
    used_runtime_fns["__w_bigint_bitwise_source_complete"] = false
    known_fns["__w_bigint_bitwise_source_complete"] = true

  # Stable consumed seams are preserve_mostcc by contract. The selected raw
  # helper may itself be fastcc after the internal calling-convention plan;
  # spell that convention on the tail call independently of the public ABI.
  bmwi = 0
  while bmwi < bitwise_bop_keys.size()
    bmop = bitwise_bop_keys[bmwi]
    bmwi += 1
    bmfn = bitwise_mut_raw_fns[bmop]
    if bmfn != nil
      bmtarget_cc = ""
      if bmfn[:call_conv] != nil && bmfn[:call_conv] != ""
        bmtarget_cc = bmfn[:call_conv] + " "
      bmwrapper = bitwise_mut_wrappers[bmop]
      fn_out << "define preserve_mostcc i64 @" + bmwrapper + "(i64 %a, i64 %b) nounwind {\n"
      fn_out << "  %r = tail call " + bmtarget_cc + "i64 @" + bmfn[:name] + "(i64 %a, i64 %b)\n"
      fn_out << "  ret i64 %r\n"
      fn_out << "}\n\n"
      used_runtime_fns[bmwrapper] = false
      known_fns[bmwrapper] = true

  big_op_fns = {}
  big_op_worker_fns = {}
  big_op_dispatchers = {}
  bfi = 0
  while bfi < mod[:functions].size()
    bff = mod[:functions][bfi]
    if bff[:source_class] == "BigInt" && bff[:source_kind] == :method
      bfm = bff[:source_method]
      if big_op_wrappers[bfm] != nil
        if bff[:overload_dispatcher] == true
          big_op_dispatchers[bfm] = true
        else
          big_op_fns[bfm] = bff
      elsif big_op_worker_names[bfm] != nil
        big_op_worker_fns[big_op_worker_names[bfm]] = bff
    bfi += 1
  # Preserve the plain-reopen choice before the worker fallback below fills
  # the same table. Exact arithmetic seams use these values so a user reopen
  # retains ordinary method-table precedence.
  bigint_plus_reopened_fn = big_op_fns["+"]
  bigint_minus_reopened_fn = big_op_fns["-"]
  bigint_times_reopened_fn = big_op_fns["*"]
  # T3 build assertion: a module that synthesized a BigInt operator
  # dispatcher but yields no seam target has broken the wrapper keying —
  # the strong symbol would silently fall to the runtime's weak C default
  # and the whole migration would revert with every gate reading green.
  bo_keys = big_op_wrappers.keys()
  boi = 0
  while boi < bo_keys.size()
    bop_check = bo_keys[boi]
    if big_op_dispatchers[bop_check] == true && big_op_fns[bop_check] == nil && big_op_worker_fns[bop_check] == nil && bitwise_raw_fns[bop_check] == nil
      << "error: BigInt#" + bop_check + " lowered a dispatcher but no seam target; __w_bigint_*_src would bind the weak C default"
      exit(1)
    # The complete raw helper owns &, |, and ^ unless a plain BigInt operator
    # body genuinely reopens that public method. Do not fall back to the old
    # shape-limited typed worker, which would create a duplicate/partial seam.
    if big_op_fns[bop_check] == nil && bitwise_raw_fns[bop_check] == nil
      big_op_fns[bop_check] = big_op_worker_fns[bop_check]
    boi += 1
  seam_decls = StringBuffer(256)
  # FIXED iteration order, never .keys(): hash iteration order differs
  # between the C VM stage-0 host and the native compiler, and the seam
  # wrappers' emission order otherwise swaps between stage 1 and stage 2
  # (an 8-line byte-identity break that only surfaces under --force).
  bop_keys = ["+", "-", "*", "&", "|", "^", "/", "%", "<<", ">>"]
  bki = 0
  while bki < bop_keys.size()
    bop = bop_keys[bki]
    bki += 1
    bigop = big_op_fns[bop]
    bitwise_raw = bitwise_raw_fns[bop]
    bitwise_reopened = bitwise_raw != nil && bigop != nil
    if bigop == nil
      bigop = bitwise_raw
    if bigop != nil
      bp_cc = ""
      if bigop[:call_conv] != nil && bigop[:call_conv] != ""
        bp_cc = bigop[:call_conv] + " "
      fn_out << "define i64 @" + big_op_wrappers[bop] + "(i64 %a, i64 %b) nounwind {\n"
      if bitwise_reopened
        # The stable bitwise seam accepts the complete integer-pair domain,
        # including `inline op BigInt`. A plain BigInt reopen is an instance
        # override and may only receive a BigInt left-hand receiver; reverse
        # mixed pairs stay on the complete raw helper.
        br_cc = ""
        if bitwise_raw[:call_conv] != nil && bitwise_raw[:call_conv] != ""
          br_cc = bitwise_raw[:call_conv] + " "
        fn_out << "  %a.tag = and i64 %a, -281474976710656\n"
        fn_out << "  %a.is_bigint = icmp eq i64 %a.tag, -1407374883553280\n"
        fn_out << "  br i1 %a.is_bigint, label %reopened, label %raw\n"
        fn_out << "reopened:\n"
        fn_out << "  %r.reopened = tail call " + bp_cc + "i64 @" + bigop[:name] + "(i64 %a, i64 %b)\n"
        fn_out << "  ret i64 %r.reopened\n"
        fn_out << "raw:\n"
        fn_out << "  %r.raw = tail call " + br_cc + "i64 @" + bitwise_raw[:name] + "(i64 %a, i64 %b)\n"
        fn_out << "  ret i64 %r.raw\n"
      else
        fn_out << "  %r = tail call " + bp_cc + "i64 @" + bigop[:name] + "(i64 %a, i64 %b)\n"
        fn_out << "  ret i64 %r\n"
      fn_out << "}\n\n"
      # This module DEFINES the seam, so no declaration may be emitted for
      # it — from the runtime list OR from the ccall auto-declare path,
      # which keys off known_fns (the wrapper is raw text, so register it).
      used_runtime_fns[big_op_wrappers[bop]] = false
      known_fns[big_op_wrappers[bop]] = true
    elsif used_runtime_fns[big_op_wrappers[bop]] == true
      # Direct-lowered call sites exist, but this module does not compile the
      # operator: a program can multiply two BigInt literals without loading
      # the class.
      emit_bigint_seam_default(fn_out, known_fns, used_runtime_fns, big_op_wrappers[bop], bigint_op_kernel(bop))

  emit_bigint_exact_seams(mod, fn_out, known_fns, used_runtime_fns, seam_decls, bigint_minus_reopened_fn, bigint_times_reopened_fn)
  if is_runtime_slice
    seams_internal = seams_out.to_s().gsub("define i64 @", "define internal i64 @").gsub("define preserve_mostcc i64 @", "define internal preserve_mostcc i64 @").gsub("define i32 @", "define internal i32 @")
    seams_out = StringBuffer(seams_internal.size() + 1024)
    seams_out << seams_internal
    fn_out = seams_out
  exported_runtime_syms = {}
  called_export_syms = {}
  emb_pre_str = embedded_ir_text.to_s()
  exfi = 0
  while exfi < mod[:functions].size()
    exf = mod[:functions][exfi]
    exsym = exf[:export_symbol]
    if exsym != nil && exsym != ""
      if ccall_needed.has_key?(exsym) || used_runtime_fns[exsym] == true || embedded_ir_calls?(emb_pre_str, exsym)
        called_export_syms[exsym] = true
      fn_out << emit_export_seam_wrapper_ir(exf, helper_attr_id)
      used_runtime_fns[exsym] = false
      known_fns[exsym] = true
      exported_runtime_syms[exsym] = true
    exfi += 1
  seams_str = seams_out.to_s()
  fn_out = body_fn_out
  fn_out << seams_str
  if session_emitter[:setup] != nil
    fn_out << session_emitter[:setup]

  # String constants that still need raw ptr access; slab emitted as constant array
  strings_out = emit_string_constants(mod[:strings], slab_info, used_ptr_ids)
  if strings_out != ""
    strings_out = strings_out + "\n"

  # w_preflight and w_slab_init_static are emitted directly in emit_function, not via an instruction
  used_runtime_fns["w_preflight"] = true
  if registers_trace_tables
    used_runtime_fns["w_trace_tables"] = true
  if slab_info != nil && slab_info[:slab_entries].size() > 0
    used_runtime_fns["w_slab_init_static"] = true

  embedded_ir_str = embedded_ir_text.to_s()
  if !uses_g_ast_store && embedded_ir_str != "" && embedded_ir_str.index("@g_ast_store") != nil
    uses_g_ast_store = true
  if !uses_g_wire_arena && embedded_ir_str != "" && embedded_ir_str.index("@g_wire_arena") != nil
    uses_g_wire_arena = true
  if used_runtime_fns["__w_fast_to_i"] == true
    used_runtime_fns["w_method_call_pic_0"] = true
    used_runtime_fns["w_string_to_i_direct"] = true
  decls_out = filter_runtime_decls(declare_runtime(), used_runtime_fns, embedded_ir_str, exported_runtime_syms) + seam_decls.to_s()
  if worker_tls
    helpers = StringBuffer(512)
    helpers << worker_tls_helper_ir(".ic") if ic_count > 0
    if rsites != nil
      rsites.each ->(slot)
        helpers << worker_tls_helper_ir(slot)
    decls_out = decls_out + helpers.to_s()
  if used_runtime_fns["__w_strbuf_byte_fast"] == true
    ccall_needed["w_strbuf_try_fill"] = 4
    decls_out = decls_out + strbuf_byte_helper_ir() + "\n"
  if used_runtime_fns["__w_array_byte_sum_fast"] == true
    ccall_needed["w_array_byte_sum"] = 3
    decls_out = decls_out + array_byte_sum_helper_ir() + "\n"
  if used_runtime_fns["__w_fast_to_i"] == true
    decls_out = decls_out + string_to_i_helper_ir() + "\n"
  if used_runtime_fns["__w_int_temp_release"] == true || used_runtime_fns["__w_parsed_int_release"] == true || need_value_release_loop_fast
    if !known_fns.has_key?("w_bigint_release_extern") && decls_out.index("@w_bigint_release_extern(") == nil
      decls_out = decls_out + "declare void @w_bigint_release_extern(i64) nounwind\n"
  if used_runtime_fns["__w_parsed_int_release"] == true
    decls_out = decls_out + parsed_int_release_helper_ir() + "\n"
  if used_runtime_fns["__w_int_temp_release"] == true
    if !known_fns.has_key?("w_int_temp_release") && decls_out.index("@w_int_temp_release(") == nil
      decls_out = decls_out + "declare void @w_int_temp_release(i64, i64, i64, i64, i64) nounwind\n"
    decls_out = decls_out + int_temp_release_helper_ir() + "\n"
  if used_runtime_fns["__w_int_alias_seal"] == true
    if !known_fns.has_key?("w_int_alias_seal") && decls_out.index("@w_int_alias_seal(") == nil
      decls_out = decls_out + "declare void @w_int_alias_seal(i64, i64) nounwind\n"
    decls_out = decls_out + int_alias_seal_helper_ir() + "\n"
  if used_runtime_fns["__w_int_result_seal"] == true
    if !known_fns.has_key?("w_int_result_seal") && decls_out.index("@w_int_result_seal(") == nil
      decls_out = decls_out + "declare void @w_int_result_seal(i64, i64, i64) nounwind\n"
    decls_out = decls_out + int_result_seal_helper_ir() + "\n"
  if need_value_release_loop_fast
    if !known_fns.has_key?("w_value_release_loop") && decls_out.index("@w_value_release_loop(") == nil
      decls_out = decls_out + "declare void @w_value_release_loop(i64, i64, i64, i64, i64, i64)\n"
    decls_out = decls_out + value_release_loop_fast_helper_ir() + "\n"
  if need_bigint_addsub_fast
    if !known_fns.has_key?("w_bigint_add_mut") && decls_out.index("@w_bigint_add_mut(") == nil
      decls_out = decls_out + "declare preserve_mostcc i64 @w_bigint_add_mut(i64, i64) nounwind cold\n"
    if !known_fns.has_key?("w_bigint_sub_mut") && decls_out.index("@w_bigint_sub_mut(") == nil
      decls_out = decls_out + "declare preserve_mostcc i64 @w_bigint_sub_mut(i64, i64) nounwind cold\n"
    decls_out = decls_out + bigint_addsub_mut_fast_helper_ir() + "\n"
  if used_runtime_fns["__w_guard_class"] == true
    decls_out = decls_out + guard_class_helper_ir() + "\n"
  need_fixed_mul = ccall_needed.has_key?("__w_bigint_mul_locked_exact")
  need_fixed_sqr = ccall_needed.has_key?("__w_bigint_sqr5_locked_exact")
  if need_fixed_mul || need_fixed_sqr
    if !known_fns.has_key?("w_bigint_mul_builtin_exact") && decls_out.index("@w_bigint_mul_builtin_exact(") == nil
      decls_out = decls_out + declare_boxed_call("w_bigint_mul_builtin_exact")
  if need_fixed_mul
    decls_out = decls_out + bigint_fixed_dispatch_ir("define private i64 @", "__w_bigint_mul_locked_exact", "mul", [2, 3, 4, 5, 6, 7, 8])
  if need_fixed_sqr
    sqr_def_kw = is_runtime_slice ? "define internal i64 @" : "define i64 @"
    sqr_widths = mod[:require_bigint_sqr8_src] == true ? [5, 6, 7, 8] : [5]
    decls_out = decls_out + bigint_fixed_dispatch_ir(sqr_def_kw, "__w_bigint_sqr5_locked_exact", "sqr", sqr_widths)
  # Slab-AST runtime globals: always emit as external declarations so
  # the inline-IR :slab_node_get_idx / :slab_node_set_idx ops can
  # reference them without per-emit-site duplication. `[` is escaped
  # because Tungsten string interpolation uses `[expr]`; `]` doesn't
  # need escaping. The linker resolves the symbols against
  # runtime/runtime.c (compiled stages) or
  # implementations/c/src/node_arena.c (C VM stage 0).
  # …but only when this module actually touches the arena (inline slab-alloc
  # fast paths / node field access). Plain programs emit neither the externs
  # nor any init call — the runtime arena is lazy (offset 0 reserved on first
  # growth inside w_node_alloc).
  if uses_g_wire_arena
    if exported_runtime_syms["w_wire_arena_reset"] == true
      decls_out = "@g_wire_arena = weak global { ptr, i32, i32, i32 } zeroinitializer, align 8\n\n" + decls_out
    else
      decls_out = "@g_wire_arena = external global { ptr, i32, i32, i32 }\n\n" + decls_out
  if uses_g_ast_store
    # WAstStore begins with its exact-width node arena; declaring the symbol
    # prefix type keeps the hot GEPs compact while the runtime owns the rest.
    if exported_runtime_syms["w_node_alloc"] == true
      decls_out = "@g_ast_store = weak global { ptr, i32, i32, \[64 x i64\] } zeroinitializer, align 8\n\n" + decls_out
    else
      decls_out = "@g_ast_store = external global { ptr, i32, i32 }\n\n" + decls_out
  if embedded_ir_str != ""
    rt_state_globals = [
      "@__w_rt_state_ptr", "@__w_rt_gc_state", "@__w_rt_sched_state",
      "@__w_rt_os_state", "@__w_rt_http_state", "@__w_rt_dns_state",
      "@__w_rt_term_state", "@__w_rt_arrays_state", "@__w_rt_bigint_state",
      "@__w_rt_numtheory_state", "@__w_rt_units_state", "@__w_rt_unicode_state",
      "@__w_rt_crypto_state", "@__w_rt_arena_state",
      "@__w_rt_bc_state", "@__w_rt_mg_state", "@__w_rt_qm_state"
    ]
    rsgi = 0
    while rsgi < rt_state_globals.size()
      rsg = rt_state_globals[rsgi]
      if embedded_ir_str.index(rsg) != nil
        globals_out << rsg + " = internal global i64 0, align 8\n"
      rsgi += 1
    # The inline BigInt slots and inverse entries are shared with
    # imported runtime functions. See core/runtime/bigint_rt.w.
    if embedded_ir_str.index("@__w_rt_bigint_cache") != nil
      globals_out << "@__w_rt_bigint_cache = internal thread_local global \[9 x i64\] zeroinitializer, align 8\n"
    rt_tls_globals = [
      "@__w_rt_tls_ptr", "@__w_rt_gc_tls", "@__w_rt_sched_tls",
      "@__w_rt_os_tls", "@__w_rt_http_tls", "@__w_rt_arrays_tls",
      "@__w_rt_units_tls",
      "@__w_rt_unicode_tls", "@__w_rt_crypto_tls"
    ]
    rtgi = 0
    while rtgi < rt_tls_globals.size()
      rtg = rt_tls_globals[rtgi]
      if embedded_ir_str.index(rtg) != nil
        globals_out << rtg + " = internal thread_local global i64 0, align 8\n"
      rtgi += 1
    if embedded_ir_str.index("@g_string_slab") != nil
      if exported_runtime_syms["w_slab_init_static"] == true
        decls_out = "@g_string_slab = weak global \[96 x i8\] zeroinitializer, align 8\n" + decls_out
      else
        decls_out = "@g_string_slab = external global \[96 x i8\], align 8\n" + decls_out
    if embedded_ir_str.index("@g_class_table") != nil
      if exported_runtime_syms["w_class_new"] == true
        decls_out = "@g_class_table = weak global \[65536 x ptr\] zeroinitializer, align 8\n" + decls_out
      else
        decls_out = "@g_class_table = external global \[65536 x ptr\], align 8\n" + decls_out
    if embedded_ir_str.index("@w_exception_stack") != nil
      if exported_runtime_syms["w_exception_push_fast"] == true || exported_runtime_syms["w_exception_push"] == true
        decls_out = "@w_exception_stack = weak thread_local global ptr null, align 8\n" + decls_out
      else
        decls_out = "@w_exception_stack = external thread_local global ptr, align 8\n" + decls_out
    if embedded_ir_str.index("@g_gc_program_slots") != nil && (linux_roots == nil || linux_roots.size() == 0)
      decls_out = "@g_gc_program_slots = weak global ptr null, align 8\n" + decls_out
    if embedded_ir_str.index("@g_gc_track") != nil
      if exported_runtime_syms["w_gc_alloc_slow"] == true || exported_runtime_syms["w_gc_register_slow"] == true || exported_runtime_syms["w_gc_enable"] == true
        decls_out = "@g_gc_track = weak global i32 0, align 4\n@g_gc_auto = weak global i32 0, align 4\n@g_gc_safepoint_req = weak global i32 0, align 4\n" + decls_out
      else
        decls_out = "@g_gc_track = external global i32, align 4\n@g_gc_auto = external global i32, align 4\n@g_gc_safepoint_req = external global i32, align 4\n" + decls_out
    if exported_runtime_syms["w_bigint_mod84_finish_raw"] == true
      decls_out = "@bn_mod84_native_preinv_cache = weak hidden thread_local global \[7 x i64\] zeroinitializer, align 8\n" + decls_out
    if embedded_ir_str.index("@g_hid_pipe") != nil
      decls_out = "@g_hid_pipe = weak global \[2 x i32\] \[i32 -1, i32 -1\], align 4\n" + decls_out
    if embedded_ir_str.index("@environ") != nil
      decls_out = "@environ = external global ptr, align 8\n" + decls_out
    if embedded_ir_str.index("@__stdinp") != nil
      decls_out = "@__stdinp = external global ptr, align 8\n" + decls_out
    if embedded_ir_str.index("@__stdoutp") != nil
      decls_out = "@__stdoutp = external global ptr, align 8\n" + decls_out
    if embedded_ir_str.index("@__stderrp") != nil
      decls_out = "@__stderrp = external global ptr, align 8\n" + decls_out
    if embedded_ir_str.index("@stdin") != nil
      decls_out = "@stdin = external global ptr, align 8\n" + decls_out
    if embedded_ir_str.index("@stdout") != nil
      decls_out = "@stdout = external global ptr, align 8\n" + decls_out
    if embedded_ir_str.index("@stderr") != nil
      decls_out = "@stderr = external global ptr, align 8\n" + decls_out
    if embedded_ir_str.index("@getifaddrs") != nil && decls_out.index("@getifaddrs(") == nil
      decls_out = "declare i32 @getifaddrs(ptr)\n" + decls_out
    if embedded_ir_str.index("@freeifaddrs") != nil && decls_out.index("@freeifaddrs(") == nil
      decls_out = "declare void @freeifaddrs(ptr)\n" + decls_out
    if embedded_ir_str.index("@log2") != nil && decls_out.index("@log2(") == nil
      decls_out = "declare double @log2(double)\n" + decls_out
    if embedded_ir_str.index("@access") != nil && decls_out.index("@access(") == nil
      decls_out = "declare i32 @access(ptr, i32)\n" + decls_out
    if embedded_ir_str.index("@flock") != nil && decls_out.index("@flock(") == nil
      decls_out = "declare i32 @flock(i32, i32)\n" + decls_out
  if decls_out != ""
    decls_out = decls_out + "\n"

  # Inline array-read fast paths: inject the private alwaysinline helper
  # definitions (plus their slow-path externs, unless already declared)
  # before the auto-declare loop below — its decls_out dedupe then skips
  # re-declaring the helper names.
  if ccall_needed.has_key?("__w_array_get_i64_fast") || ccall_needed.has_key?("__w_array_idx_i64_fast")
    # memory(read) on the get/idx slow twins: the fast helpers only load + tail
    # into these, so the function-attrs pass infers the whole inlined helper is
    # read-only and can hoist/CSE `a[i]` reads.
    if !known_fns.has_key?("w_array_get_i64") && decls_out.index("@w_array_get_i64(") == nil
      decls_out = decls_out + "declare i64 @w_array_get_i64(i64, i64) nounwind willreturn memory(read)\n"
    if !known_fns.has_key?("w_array_idx_i64") && decls_out.index("@w_array_idx_i64(") == nil
      decls_out = decls_out + "declare i64 @w_array_idx_i64(i64, i64) nounwind willreturn memory(read)\n"
    decls_out = decls_out + array_fast_helpers_ir() + "\n"

  # Inline array-write fast path — separate injection so read-only modules never
  # emit it. Its cold path re-boxes the index and calls the body-safe w_array_set
  # (raises on immutable AST body refs) rather than the WArray-assuming
  # w_array_set_i64, so the general `a[i]=x` site stays sound.
  if ccall_needed.has_key?("__w_array_set_i64_fast")
    if !known_fns.has_key?("w_array_set") && decls_out.index("@w_array_set(") == nil
      decls_out = decls_out + "declare i64 @w_array_set(i64, i64, i64) nounwind\n"
    if !known_fns.has_key?("w_int") && decls_out.index("@w_int(") == nil
      decls_out = decls_out + "declare i64 @w_int(i64) nounwind\n"
    decls_out = decls_out + array_set_fast_helper_ir() + "\n"

  # Inline comparison fast paths — same injection scheme, one helper per
  # comparison actually used by this module.
  cmp_fast_specs = [
    ["__w_eq_fast", "w_eq", "eq", false],
    ["__w_neq_fast", "w_neq", "ne", false],
    ["__w_eq_lit_fast", "w_eq_lit", "eq", false],
    ["__w_neq_lit_fast", "w_neq_lit", "ne", false],
    ["__w_lt_fast", "w_lt", "slt", true],
    ["__w_gt_fast", "w_gt", "sgt", true],
    ["__w_lte_fast", "w_lte", "sle", true],
    ["__w_gte_fast", "w_gte", "sge", true]
  ]
  cfi = 0
  while cfi < cmp_fast_specs.size()
    cf = cmp_fast_specs[cfi]
    if ccall_needed.has_key?(cf[0])
      if !known_fns.has_key?(cf[1]) && decls_out.index("@" + cf[1] + "(") == nil
        decls_out = decls_out + "declare i64 @" + cf[1] + "(i64, i64) nounwind\n"
      decls_out = decls_out + cmp_fast_helper_ir(cf[0], cf[1], cf[2], cf[3]) + "\n"
    cfi += 1

  # BigInt zero/sign compare fast paths (lowering's `big <op> 0` arm) —
  # same injection scheme, one helper per relation actually used.
  zero_cmp_specs = [
    ["__w_eq0_big_fast", "w_eq", "eq"],
    ["__w_lt0_big_fast", "w_lt", "slt"],
    ["__w_gt0_big_fast", "w_gt", "sgt"],
    ["__w_lte0_big_fast", "w_lte", "sle"],
    ["__w_gte0_big_fast", "w_gte", "sge"]
  ]
  zci = 0
  while zci < zero_cmp_specs.size()
    zc = zero_cmp_specs[zci]
    if ccall_needed.has_key?(zc[0])
      if !known_fns.has_key?(zc[1]) && decls_out.index("@" + zc[1] + "(") == nil
        decls_out = decls_out + "declare i64 @" + zc[1] + "(i64, i64) nounwind\n"
      decls_out = decls_out + bigint_zero_cmp_fast_helper_ir(zc[0], zc[1], zc[2]) + "\n"
    zci += 1

  # Literal string/symbol == fast path (lowering's :EQ/:NEQ literal arm calls
  # __w_streq_fast with the canonical constant as %lit).
  if ccall_needed.has_key?("__w_streq_fast")
    if !known_fns.has_key?("w_eq") && decls_out.index("@w_eq(") == nil
      decls_out = decls_out + "declare i64 @w_eq(i64, i64) nounwind\n"
    decls_out = decls_out + streq_fast_helper_ir() + "\n"

  # Var-var string == fast path (lowering's :string type-fact arm).
  if ccall_needed.has_key?("__w_streq2_fast")
    if !known_fns.has_key?("w_eq") && decls_out.index("@w_eq(") == nil
      decls_out = decls_out + "declare i64 @w_eq(i64, i64) nounwind\n"
    decls_out = decls_out + streq2_fast_helper_ir() + "\n"

  if ccall_needed.has_key?("__w_switch_canonical_fast")
    if !known_fns.has_key?("w_switch_canonical") && decls_out.index("@w_switch_canonical(") == nil
      decls_out = decls_out + "declare i64 @w_switch_canonical(i64) nounwind\n"
    decls_out = decls_out + switch_canonical_fast_helper_ir() + "\n"

  # Typed String#[]: the private wrapper guards the memory(none) SSO leaf;
  # only its slab/heap/rope fallback calls the conservatively-declared runtime
  # entry. Never transfer the leaf's attributes to w_string_idx_raw itself.
  if ccall_needed.has_key?("__w_string_idx_fast")
    if !known_fns.has_key?("w_string_idx_raw") && decls_out.index("@w_string_idx_raw(") == nil
      decls_out = decls_out + "declare i64 @w_string_idx_raw(i64, i64) nounwind\n"
    decls_out = decls_out + string_idx_fast_helper_ir() + "\n"

  # Typed String#size: unlike subscript, the slow path is itself read-only,
  # so the wrapper may honestly carry memory(read) while its SSO leaf carries
  # the stronger memory(none) contract.
  if ccall_needed.has_key?("__w_string_byte_length_fast")
    if !known_fns.has_key?("w_string_byte_length") && decls_out.index("@w_string_byte_length(") == nil
      decls_out = decls_out + "declare i64 @w_string_byte_length(i64) nounwind willreturn memory(read)\n"
    decls_out = decls_out + string_size_fast_helper_ir() + "\n"

  # Boxed +/- fast paths (op map routes :PLUS/:MINUS to these helpers).
  # Both plain replacements and typed replacement workers must also
  # win when the operand types were unknown during lowering.
  plus_override = bigint_plus_reopened_fn != nil || (big_op_fns["+"] != nil && big_op_fns["+"][:bigint_worker_reopened] == true)
  minus_override = bigint_minus_reopened_fn != nil || (big_op_fns["-"] != nil && big_op_fns["-"][:bigint_worker_reopened] == true)
  times_override = bigint_times_reopened_fn != nil || (big_op_fns["*"] != nil && big_op_fns["*"][:bigint_worker_reopened] == true)
  arith_fast_specs = [
    ["__w_add_fast", "w_add", "add", plus_override ? big_op_wrappers["+"] : nil],
    ["__w_sub_fast", "w_sub", "sub", minus_override ? big_op_wrappers["-"] : nil]
  ]
  afi = 0
  while afi < arith_fast_specs.size()
    af = arith_fast_specs[afi]
    if ccall_needed.has_key?(af[0])
      if !known_fns.has_key?(af[1]) && decls_out.index("@" + af[1] + "(") == nil
        decls_out = decls_out + "declare i64 @" + af[1] + "(i64, i64) nounwind\n"
      decls_out = decls_out + arith_fast_helper_ir(af[0], af[1], af[2], af[3]) + "\n"
    afi += 1

  # Boxed & | ^ / * / << >> fast paths + inline box/unbox wrappers, same
  # injection scheme as the arith helpers above.
  bitop_fast_specs = [
    ["__w_bxor_fast", "w_bit_xor", "xor", "^"],
    ["__w_band_fast", "w_bit_and", "and", "&"],
    ["__w_bor_fast", "w_bit_or", "or", "|"]
  ]
  bfi = 0
  while bfi < bitop_fast_specs.size()
    bf = bitop_fast_specs[bfi]
    if ccall_needed.has_key?(bf[0])
      if !known_fns.has_key?(bf[1]) && decls_out.index("@" + bf[1] + "(") == nil
        decls_out = decls_out + "declare i64 @" + bf[1] + "(i64, i64) nounwind\n"
      # The raw integer helper handles both orders of a mixed pair.
      # Its wrapper also dispatches a plain BigInt-left override.
      bit_seam = bitwise_raw_fns[bf[3]] != nil ? big_op_wrappers[bf[3]] : nil
      decls_out = decls_out + bitop_fast_helper_ir(bf[0], bf[1], bf[2], bit_seam) + "\n"
    bfi += 1
  if ccall_needed.has_key?("__w_mul_fast")
    if !known_fns.has_key?("w_mul") && decls_out.index("@w_mul(") == nil
      decls_out = decls_out + "declare i64 @w_mul(i64, i64) nounwind\n"
    decls_out = decls_out + "declare { i64, i1 } @llvm.smul.with.overflow.i64(i64, i64)\n"
    decls_out = decls_out + mul_fast_helper_ir(times_override) + "\n"
  divmod_fast_specs = [
    ["__w_div_fast", "w_div", "sdiv"],
    ["__w_mod_fast", "w_mod", "srem"]
  ]
  dfi = 0
  while dfi < divmod_fast_specs.size()
    df = divmod_fast_specs[dfi]
    if ccall_needed.has_key?(df[0])
      if !known_fns.has_key?(df[1]) && decls_out.index("@" + df[1] + "(") == nil
        decls_out = decls_out + "declare i64 @" + df[1] + "(i64, i64) nounwind\n"
      decls_out = decls_out + divmod_fast_helper_ir(df[0], df[1], df[2]) + "\n"
    dfi += 1
  if ccall_needed.has_key?("__w_shl_fast")
    if !known_fns.has_key?("w_bit_shl") && decls_out.index("@w_bit_shl(") == nil
      decls_out = decls_out + "declare i64 @w_bit_shl(i64, i64) nounwind\n"
    decls_out = decls_out + shift_fast_helper_ir("__w_shl_fast", "w_bit_shl", true) + "\n"
  if ccall_needed.has_key?("__w_shr_fast")
    if !known_fns.has_key?("w_bit_shr") && decls_out.index("@w_bit_shr(") == nil
      decls_out = decls_out + "declare i64 @w_bit_shr(i64, i64) nounwind\n"
    decls_out = decls_out + shift_fast_helper_ir("__w_shr_fast", "w_bit_shr", false) + "\n"
  if ccall_needed.has_key?("__w_int_fast")
    if !known_fns.has_key?("w_int") && decls_out.index("@w_int(") == nil
      decls_out = decls_out + "declare i64 @w_int(i64) nounwind\n"
    decls_out = decls_out + int_fast_helper_ir() + "\n"
  if ccall_needed.has_key?("__w_to_i64_fast")
    if !known_fns.has_key?("w_expect_i64") && decls_out.index("@w_expect_i64(") == nil
      decls_out = decls_out + "declare i64 @w_expect_i64(i64) nounwind\n"
    decls_out = decls_out + to_i64_fast_helper_ir() + "\n"
  if ccall_needed.has_key?("__w_ta_bounds_check") || ccall_needed.has_key?("__w_ta_bounds_check_boxed")
    if ccall_needed.has_key?("__w_ta_bounds_check")
      if !known_fns.has_key?("w_typed_index_error") && decls_out.index("@w_typed_index_error(") == nil
        decls_out = decls_out + "declare void @w_typed_index_error(i64, i64) cold nounwind\n"
      decls_out = decls_out + ta_bounds_check_helper_ir(false) + "\n"
    if ccall_needed.has_key?("__w_ta_bounds_check_boxed")
      if !known_fns.has_key?("w_typed_index_error_boxed") && decls_out.index("@w_typed_index_error_boxed(") == nil
        decls_out = decls_out + "declare void @w_typed_index_error_boxed(i64, i64) cold nounwind\n"
      decls_out = decls_out + ta_bounds_check_helper_ir(true) + "\n"
  if ccall_needed.has_key?("__w_ta_frozen") || ccall_needed.has_key?("__w_ta_frozen_or_nil")
    decls_out = decls_out + ta_frozen_helper_ir() + ta_frozen_or_nil_helper_ir() + "\n"
  if ccall_needed.has_key?("__w_cast_i64_fast")
    if !known_fns.has_key?("w_cast_i64") && decls_out.index("@w_cast_i64(") == nil
      decls_out = decls_out + "declare i64 @w_cast_i64(i64) nounwind\n"
    decls_out = decls_out + to_i64_fast_helper_ir("__w_cast_i64_fast", "w_cast_i64") + "\n"
  if ccall_needed.has_key?("__w_case_int_key_fast")
    if !known_fns.has_key?("w_case_int_key") && decls_out.index("@w_case_int_key(") == nil
      decls_out = decls_out + "declare i64 @w_case_int_key(i64) nounwind\n"
    decls_out = decls_out + to_i64_fast_helper_ir("__w_case_int_key_fast", "w_case_int_key") + "\n"
  if ccall_needed.has_key?("__w_case_int_key_lit_fast")
    if !known_fns.has_key?("w_case_int_key_lit") && decls_out.index("@w_case_int_key_lit(") == nil
      decls_out = decls_out + "declare i64 @w_case_int_key_lit(i64) nounwind\n"
    decls_out = decls_out + to_i64_fast_helper_ir("__w_case_int_key_lit_fast", "w_case_int_key_lit") + "\n"
  if ccall_needed.has_key?("__w_num_to_f64_fast")
    if !known_fns.has_key?("w_num_to_f64") && decls_out.index("@w_num_to_f64(") == nil
      decls_out = decls_out + "declare double @w_num_to_f64(i64) nounwind memory(read)\n"
    decls_out = decls_out + num_to_f64_fast_helper_ir() + "\n"
  if ccall_needed.has_key?("__w_f64_to_int_fast")
    if !known_fns.has_key?("w_f64_bits_to_int") && decls_out.index("@w_f64_bits_to_int(") == nil
      decls_out = decls_out + "declare i64 @w_f64_bits_to_int(i64) nounwind\n"
    if decls_out.index("@llvm.fabs.f64(") == nil && embedded_ir_str.index("@llvm.fabs.f64(") == nil
      decls_out = decls_out + "declare double @llvm.fabs.f64(double)\n"
    decls_out = decls_out + f64_to_int_fast_helper_ir() + "\n"
  if ccall_needed.has_key?("__w_array_lit_store")
    decls_out = decls_out + array_lit_store_helper_ir() + "\n"
    if decls_out.index("@llvm.memcpy.p0.p0.i64(") == nil && embedded_ir_str.index("@llvm.memcpy.p0.p0.i64(") == nil
      decls_out = decls_out + "declare void @llvm.memcpy.p0.p0.i64(ptr noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg)\n"
    decls_out = decls_out + array_lit_copy_helper_ir() + "\n"

  bit_count_intrinsic_specs = [
    ["__w_bit_ctpop_u32", "ctpop", 32, false],
    ["__w_bit_ctpop_u64", "ctpop", 64, false],
    ["__w_bit_ctlz_u32", "ctlz", 32, true],
    ["__w_bit_ctlz_u64", "ctlz", 64, true],
    ["__w_bit_cttz_u32", "cttz", 32, true],
    ["__w_bit_cttz_u64", "cttz", 64, true]
  ]
  bci = 0
  while bci < bit_count_intrinsic_specs.size()
    spec = bit_count_intrinsic_specs[bci]
    if ccall_needed.has_key?(spec[0])
      decls_out = decls_out + bit_count_intrinsic_helper_ir(spec[0], spec[1], spec[2], spec[3]) + "\n"
    bci += 1

  raw_sys_helpers = [
    "__w_raw_load_i8", "__w_raw_load_u16", "__w_raw_load_i16", "__w_raw_load_i32",
    "__w_raw_load_f32", "__w_raw_load_f64",
    "__w_raw_store_u16", "__w_raw_store_u32", "__w_raw_store_u64",
    "__w_raw_store_f32", "__w_raw_store_f64",
    "__w_ptr_load_u16", "__w_ptr_load_u32", "__w_ptr_load_u64",
    "__w_ptr_store_u16", "__w_ptr_store_u32", "__w_ptr_store_u64",
    "__w_raw_memcpy", "__w_raw_memmove", "__w_raw_memset", "__w_raw_memcmp",
    "__w_raw_malloc", "__w_raw_calloc", "__w_raw_realloc", "__w_raw_free",
    "__w_raw_atomic_load_u32", "__w_raw_atomic_store_u32",
    "__w_raw_atomic_load_u64", "__w_raw_atomic_store_u64",
    "__w_raw_atomic_cas_u64", "__w_raw_atomic_fetch_add_u64",
    "__w_bit_bswap_u16", "__w_bit_bswap_u32", "__w_bit_bswap_u64"
  ]
  if ccall_needed.has_key?("__w_raw_memcpy") && decls_out.index("@llvm.memcpy.p0.p0.i64(") == nil && embedded_ir_str.index("@llvm.memcpy.p0.p0.i64(") == nil
    decls_out = decls_out + "declare void @llvm.memcpy.p0.p0.i64(ptr noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg)\n"
  if ccall_needed.has_key?("__w_raw_memmove") && decls_out.index("@llvm.memmove.p0.p0.i64(") == nil && embedded_ir_str.index("@llvm.memmove.p0.p0.i64(") == nil
    decls_out = decls_out + "declare void @llvm.memmove.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg)\n"
  if (ccall_needed.has_key?("__w_raw_memset") || used_runtime_fns["__w_strbuf_byte_fast"] == true) && decls_out.index("@llvm.memset.p0.i64(") == nil && embedded_ir_str.index("@llvm.memset.p0.i64(") == nil
    decls_out = decls_out + "declare void @llvm.memset.p0.i64(ptr nocapture writeonly, i8, i64, i1 immarg)\n"
  if ccall_needed.has_key?("__w_raw_memcmp") && decls_out.index("@memcmp(") == nil && embedded_ir_str.index("@memcmp(") == nil
    decls_out = decls_out + "declare i32 @memcmp(ptr nocapture readonly, ptr nocapture readonly, i64) nounwind willreturn memory(read)\n"
  if ccall_needed.has_key?("__w_raw_malloc") && decls_out.index("@malloc(") == nil && embedded_ir_str.index("@malloc(") == nil
    decls_out = decls_out + "declare ptr @malloc(i64) nounwind\n"
  if ccall_needed.has_key?("__w_raw_calloc") && decls_out.index("@calloc(") == nil && embedded_ir_str.index("@calloc(") == nil
    decls_out = decls_out + "declare ptr @calloc(i64, i64) nounwind\n"
  if ccall_needed.has_key?("__w_raw_realloc") && decls_out.index("@realloc(") == nil && embedded_ir_str.index("@realloc(") == nil
    decls_out = decls_out + "declare ptr @realloc(ptr, i64) nounwind\n"
  if ccall_needed.has_key?("__w_raw_free") && decls_out.index("@free(") == nil && embedded_ir_str.index("@free(") == nil
    decls_out = decls_out + "declare void @free(ptr) nounwind\n"
  has_heap_words = exported_runtime_syms["w_mem_guard_malloc"] == true
  rsh_i = 0
  while rsh_i < raw_sys_helpers.size()
    rsh_name = raw_sys_helpers[rsh_i]
    if ccall_needed.has_key?(rsh_name)
      decls_out = decls_out + (has_heap_words ? runtime_heap_helper_ir(rsh_name) : raw_sys_intrinsic_helper_ir(rsh_name)) + "\n"
    rsh_i += 1

  # Emit declarations for call targets not defined in this module. The
  # already-declared check was a decls_out.index(search_str) — a full strstr
  # over the growing declaration string PER ccall target, i.e. O(targets x
  # decls length). Scan the declaration/definition lines once into a name set
  # (the declared name is the first @token on a `declare`/`define` line) and
  # test membership in O(1) instead; emit_artifact was a top compile fn and
  # this strstr its hottest leaf.
  declared_names = {}
  decl_lines = decls_out.split("\n")
  dli = 0
  while dli < decl_lines.size()
    dl = decl_lines[dli]
    if dl.starts_with?("declare") || dl.starts_with?("define")
      at = dl.index("@")
      if at != nil
        paren = dl.index("(")
        if paren != nil && paren > at
          declared_names[dl.slice(at + 1, paren - at - 1)] = true
    dli += 1
  ccall_keys = ccall_needed.keys()
  ck = 0
  while ck < ccall_keys.size()
    iname = ccall_keys[ck]
    if !known_fns.has_key?(iname) && !declared_names.has_key?(iname)
      argc = ccall_needed[iname]
      decl_ret = "i64"
      params = []
      wce = wire_contracts[iname]
      if wce != nil && wce[:contract] != nil
        wcstr = wce[:contract]
        wclp = wcstr.index("(")
        wcrp = wcstr.index(")")
        if wclp != nil && wcrp != nil && wcrp > wclp
          decl_ret = wcstr.slice(0, wclp)
          wcinner = wcstr.slice(wclp + 1, wcrp - wclp - 1)
          if wcinner != ""
            params = wcinner.split(",")
      else
        pi = 0
        while pi < argc
          params.push("i64")
          pi += 1
      # Pure size accessors read one header field, never raise, always return —
      # memory(read) lets LICM hoist/CSE `arr.size` out of loops. These come only
      # through the auto-declare path (no declare_fn entry), so tag them here.
      tail_attrs = "nounwind"
      if iname in ("w_big_array_size" "w_small_array_size" "w_node_kind_sym" "w_wire_kind_sym")
        tail_attrs = "nounwind willreturn memory(read)"
      decls_out = decls_out + "declare " + decl_ret + " @" + iname + "(" + params.join(", ") + ") " + tail_attrs + "\n"
      declared_names[iname] = true
    ck += 1
  if decls_out != ""
    decls_out = attach_base_attr_group_to_defines(decls_out, helper_attr_id) + "\n"

  fn_meta_out = ""
  call_site_out = ""
  llvm_used_out = ""
  if mod[:enhanced_stacktraces] != false && !is_runtime_slice
    precollected_sites = {sites: cs_sites, files: cs_files, file_list: cs_file_list}
    fn_meta_out = emit_fn_meta_table(mod, emit_blockaddress_sites)
    call_site_out = emit_call_site_table(mod, precollected_sites, emit_blockaddress_sites)
    llvm_used_out = emit_stacktrace_llvm_used(call_site_out.index("@__w_ic_site_sparse") != nil, !emit_blockaddress_sites)
    if registers_trace_tables
      call_site_out = call_site_out + emit_trace_tables(call_site_out.index("@__w_ic_site_sparse") != nil)

  alias_lines = profile_symbol_alias_lines(mod, rendered_fn_texts)

  attr_groups_out = emit_function_attr_groups(attr_groups)
  tbaa_out = tbaa_metadata_defs()
  novec_out = novec_loop_md_defs()
  ewscope_out = ewscope_md_defs(max_ewscope_sites)
  ascope_out = alias_scope_md_defs(max_ascope_slots)
  globals_str = globals_out.to_s()
  fn_str = fn_out.to_s()

  emitter_last_artifact_state[:link_features] = compute_module_link_features(declared_names, known_fns, mod[:strings], saw_lchs_mcall, embedded_ir_str, exported_runtime_syms, called_export_syms)
  strings_str = strings_out
  if !is_runtime_slice && !emit_blockaddress_sites && mod[:no_static_slab] != true && !emit_target_is_wasm(mod) && !windows_target
    emitter_last_artifact_state[:shard_plan] = {
      header: header,
      decls_out: decls_out,
      globals_str: globals_str,
      strings_str: strings_str,
      functions: mod[:functions],
      rendered_fn_texts: rendered_fn_texts,
      seams_str: seams_str,
      fn_meta_out: fn_meta_out,
      call_site_out: call_site_out,
      llvm_used_out: llvm_used_out,
      base_md_str: attr_groups_out + tbaa_out,
      novec_out: novec_out,
      ewscope_out: ewscope_out,
      ascope_out: ascope_out,
      tail_md_str: attr_groups_out + tbaa_out + novec_out + ewscope_out + ascope_out,
      alias_lines: alias_lines
    }

  final_out = StringBuffer(header.size() + decls_out.size() + globals_str.size() + strings_out.size() + fn_str.size() + fn_meta_out.size() + call_site_out.size() + llvm_used_out.size() + attr_groups_out.size() + tbaa_out.size() + novec_out.size() + ewscope_out.size() + ascope_out.size() + 64)
  final_out << header
  final_out << decls_out
  final_out << globals_str
  final_out << strings_out
  final_out << fn_str
  ali = 0
  while ali < alias_lines.size()
    if alias_lines[ali] != nil
      final_out << alias_lines[ali]
    ali += 1
  final_out << fn_meta_out
  final_out << call_site_out
  final_out << llvm_used_out
  final_out << attr_groups_out
  final_out << tbaa_out
  final_out << novec_out
  final_out << ewscope_out
  final_out << ascope_out
  final_out.to_s()

# -- Emit a single function --

-> hidden_exit_label_for_inst(inst, arm64_target = true, emit_blockaddress_sites = true)
  op = wire_kind(inst)
  if op == :load_i64 || op == :store_i64 || op == :br || op == :cond_br || op == :call_loc_set_col || op == :ret_i64 || op == :phi_ssa || op == :alloca_i64 || op == :icmp_i64 || op == :truthy_inline || op == :add_i64 || op == :sub_i64 || op == :nanbox_int || op == :nanunbox_int || op == :nanbox_bool || op == :scope_push || op == :scope_pop
    return nil
  if op == :call_direct_i64 || op == :call_direct_void
    if emit_blockaddress_sites && wire_get(inst, :src_line) != nil && wire_get(inst, :loc_site_id) != nil
      return "csd." + wire_get(inst, :loc_site_id).to_s() + ".ret"
    return nil
  if op == :call_method_i64
    if wire_get(inst, :devirt_fn) != nil || wire_get(inst, :construct_fn) != nil
      return "dv." + wire_get(inst, :ic_id).to_s() + ".done"
    if emit_blockaddress_sites && wire_get(inst, :src_line) != nil
      return "cs." + wire_get(inst, :ic_id).to_s() + ".ret"
    return nil
  # Portable (non-arm64) lowering of the asm-backed carry ops renders a
  # real IR loop whose final block is the instruction's exit.
  if op == :asm_add_no && !arm64_target
    return "ano.exit." + wire_get(inst, :temp).slice(1, wire_get(inst, :temp).size() - 1)
  if op == :asm_sub_no && !arm64_target
    return "sno.exit." + wire_get(inst, :temp).slice(1, wire_get(inst, :temp).size() - 1)
  if op == :asm_add_uneq && !arm64_target
    return "aue.x." + wire_get(inst, :temp).slice(1, wire_get(inst, :temp).size() - 1)
  if op == :asm_sub_uneq && !arm64_target
    return "sue.x." + wire_get(inst, :temp).slice(1, wire_get(inst, :temp).size() - 1)
  if op == :asm_addmul1 && !arm64_target
    return "am1.exit." + wire_get(inst, :temp).slice(1, wire_get(inst, :temp).size() - 1)
  if op == :asm_mulbase && !arm64_target
    return "mb.exit." + wire_get(inst, :temp).slice(1, wire_get(inst, :temp).size() - 1)
  if op == :array_size_raw
    return "asz." + wire_get(inst, :temp).slice(1, wire_get(inst, :temp).size() - 1) + ".done"
  if op == :poly_array_guard
    return "pag." + wire_get(inst, :temp).slice(1, wire_get(inst, :temp).size() - 1) + ".out"
  if op == :slab_alloc_init
    return "sai_" + wire_get(inst, :temp).slice(1, wire_get(inst, :temp).size() - 1) + "_merge"
  if op in (:add_i48_checked :sub_i48_checked :mul_i48_checked)
    return "ovf.merge." + wire_get(inst, :block_id).to_s()
  if op in (:add_i48_guarded :sub_i48_guarded :mul_i48_guarded)
    return "g.done." + wire_get(inst, :block_id).to_s()
  nil

-> build_phi_label_redirects(f, arm64_target = true, emit_blockaddress_sites = true)
  redirect = {}
  bi = 0
  while bi < f[:blocks].size()
    blk = f[:blocks][bi]
    exit_label = blk[:label]
    ii = 0
    while ii < blk[:instructions].size()
      hidden = hidden_exit_label_for_inst(blk[:instructions][ii], arm64_target, emit_blockaddress_sites)
      if hidden != nil
        exit_label = hidden
      ii += 1
    if exit_label != blk[:label]
      redirect[blk[:label]] = exit_label
    bi += 1
  redirect

-> redirect_phi_label(label, redirect)
  if redirect == nil
    return label
  current = label
  seen = {}
  while current != nil && redirect[current] != nil && seen[current] != true
    seen[current] = true
    current = redirect[current]
  if current == nil
    return label
  current

-> attach_base_attr_group_to_defines(ir_text, helper_attr_id = 0)
  attr_tag = " #" + helper_attr_id.to_s() + " {"
  lines = ir_text.split("\n")
  out = StringBuffer(ir_text.size() + 256)
  li = 0
  nlines = lines.size()
  while li < nlines
    ln = lines[li]
    if ln.starts_with?("define ") && ln.ends_with?(" {") && ln.index("#") == nil
      out << ln.slice(0, ln.size() - 2)
      out << attr_tag
    else
      out << ln
    if li + 1 < nlines
      out << "\n"
    li += 1
  out.to_s()

# Embedded `ll` body: the fn's LLVM IR was written by hand in the source.
# Emit the define wrapper with the .w parameter names (all i64: machine ints
# raw, typed arrays as start-corrected element-0 data addresses) and splice
# the text verbatim.  The body owns its control flow and must `ret`.
-> emit_embedded_ll_function(f, helper_attr_id = 0)
  out = StringBuffer(1024 + f[:embedded_ll].size())
  out << "define internal "
  out << f[:return_type]
  out << " @"
  out << f[:name]
  out << "("
  out << emit_param_signature(f)
  out << ") nounwind"
  # Embedded IR may explicitly request call-site integration without adding
  # a parser-level annotation. The marker stays an LLVM comment inside the
  # body; the only emitted-code effect is this function attribute.
  inline_marker = f[:embedded_ll].index("; tungsten:alwaysinline") != nil
  noinline_marker = f[:embedded_ll].index("; tungsten:noinline") != nil
  if inline_marker && noinline_marker
    raise "embedded ll function cannot request both alwaysinline and noinline"
  inline_enabled = env("TUNGSTEN_EMBEDDED_LL_INLINE") != "0"
  if noinline_marker
    out << " noinline"
  elsif inline_marker && inline_enabled
    out << " alwaysinline"
  out << " #" + helper_attr_id.to_s() + " {\n"
  out << f[:embedded_ll]
  if !f[:embedded_ll].ends_with?("\n")
    out << "\n"
  out << "}\n"
  out.to_s()
# Embedded `asm` body: whole-function assembly for the target emitted as
# module-level asm under the fn's (Darwin-mangled) symbol, plus a declare so
# raw-ABI call sites link against it.  Parameters arrive in the target's
# argument registers (x0..x7; rdi, rsi, rdx, rcx, r8, r9); the body must `ret`.
-> emit_embedded_asm_function(f)
  out = StringBuffer(1024 + f[:embedded_asm].size())
  asm_prefix = f[:is_macho] == false ? "" : "_"
  out << "module asm \".text\"\n"
  out << "module asm \".balign 64\"\n"
  if env("TUNGSTEN_RUNTIME_SLICE") != "1"
    out << "module asm \".globl " + asm_prefix + f[:name] + "\"\n"
  out << "module asm \"" + asm_prefix + f[:name] + ":\"\n"
  lines = f[:embedded_asm].split("\n")
  i = 0
  while i < lines.size()
    line = lines[i]
    if line.strip().size() > 0
      out << "module asm \"" + escape_llvm_string(line) + "\"\n"
    i += 1
  out << "declare "
  out << f[:return_type]
  out << " @"
  out << f[:name]
  out << "("
  parts = []
  j = 0
  while j < f[:params].size()
    parts.push("i64")
    j += 1
  out << parts.join(", ")
  out << ") nounwind\n"
  out.to_s()

# The emitted triple decides per-arch instruction selection (the asm-backed
# carry ops emit hand templates on arm64 and portable IR loops elsewhere).
-> emit_target_is_arm64(mod)
  triple = mod[:llvm_triple]
  if triple == nil
    return true
  triple.index("arm64") != nil || triple.index("aarch64") != nil

-> emit_target_is_wasm(mod)
  triple = mod[:llvm_triple]
  triple != nil && triple.starts_with?("wasm")

-> emit_target_is_windows(mod)
  triple = mod[:llvm_triple]
  if triple == nil
    return false
  triple.index("windows") != nil || triple.index("mingw") != nil || triple.index("msvc") != nil

-> const_array_lit_step(instrs, j, ninstrs, string_wvs)
  inst = instrs[j]
  op = wire_kind(inst)
  if op == :call_direct_i64 && wire_get(inst, :name) == "__w_array_lit_store" && wire_get(inst, :src_line) == nil
    args = wire_get(inst, :args)
    if wire_sequence_size(args) == 3
      idx_str = wire_sequence_get(args, 1)
      val_str = wire_sequence_get(args, 2)
      if idx_str != nil && idx_str.size() > 0 && idx_str[0] != "%" && val_str != nil && val_str.size() > 0 && val_str[0] != "%"
        return {arr: wire_sequence_get(args, 0), idx: idx_str.to_i(), val: val_str, temp: wire_get(inst, :temp), step: 1}
    return nil
  if (op == :string_i64 || op == :symbol_i64) && string_wvs != nil && j + 1 < ninstrs
    swv = string_wvs[wire_get(inst, :string_id)]
    if swv != nil
      next_inst = instrs[j + 1]
      if wire_kind(next_inst) == :call_direct_i64 && wire_get(next_inst, :name) == "__w_array_lit_store" && wire_get(next_inst, :src_line) == nil
        args = wire_get(next_inst, :args)
        if wire_sequence_size(args) == 3 && wire_sequence_get(args, 2) == wire_get(inst, :temp)
          idx_str = wire_sequence_get(args, 1)
          if idx_str != nil && idx_str.size() > 0 && idx_str[0] != "%"
            lit = op == :symbol_i64 ? llvm_wvalue_literal(swv + 1) : llvm_wvalue_literal(swv)
            return {arr: wire_sequence_get(args, 0), idx: idx_str.to_i(), val: lit, temp: wire_get(next_inst, :temp), step: 2}
  if op == :nanbox_int && j + 1 < ninstrs
    raw_str = wire_get(inst, :raw).to_s()
    ch = raw_str.slice(0, 1)
    if ch != nil && (ch == "-" || (ch >= "0" && ch <= "9"))
      next_inst = instrs[j + 1]
      if wire_kind(next_inst) == :call_direct_i64 && wire_get(next_inst, :name) == "__w_array_lit_store" && wire_get(next_inst, :src_line) == nil
        args = wire_get(next_inst, :args)
        if wire_sequence_size(args) == 3 && wire_sequence_get(args, 2) == wire_get(inst, :temp)
          idx_str = wire_sequence_get(args, 1)
          if idx_str != nil && idx_str.size() > 0 && idx_str[0] != "%"
            wval = (raw_str.to_i() & 281474976710655) | -1688849860263936
            lit = llvm_wvalue_literal(wval)
            return {arr: wire_sequence_get(args, 0), idx: idx_str.to_i(), val: lit, temp: wire_get(next_inst, :temp), step: 2}
  nil

# Readable profiler symbols. Function symbols are content hashes (__wy_…),
# which `sample`, Instruments and other symbolicators print verbatim. Give each
# hashed function a hidden alias named after its source (`w:jpeg_huff`,
# `w:Codepoint#upcase`; a repeated name gets the hash appended): the linker keeps
# it as a local symbol at the same address, and profilers show it. The hashed
# name stays the definition, so caching and the sidemap are unchanged.
# TUNGSTEN_SYMBOL_ALIASES=0 turns it off; wasm and Windows targets skip it.
# Answers one alias line (or nil) per mod[:functions] entry, so a sharded
# build can place each alias in the module that defines its function.
-> profile_symbol_alias_lines(mod, rendered_fn_texts)
  fns = mod[:functions]
  lines = Array.new(fns.size())
  if env("TUNGSTEN_SYMBOL_ALIASES") == "0" || env("TUNGSTEN_RUNTIME_SLICE") == "1"
    return lines
  triple = mod[:llvm_triple]
  if triple != nil && (triple.index("wasm") != nil || triple.index("windows") != nil)
    return lines
  used = {}
  i = 0
  while i < fns.size()
    f = fns[i]
    nm = f[:name]
    txt = rendered_fn_texts == nil || i >= rendered_fn_texts.size() ? nil : rendered_fn_texts[i]
    defined_here = txt != nil && txt.index("define ") != nil && txt.index("@" + f[:name] + "(") != nil
    if defined_here && nm != nil && nm.starts_with?("__wy_") && f[:embedded_asm] == nil && f[:blocks] != nil && f[:blocks].size() > 0
      display = fn_meta_display_name(f)
      if display == nil || display == "" || display.starts_with?("__wy_")
        display = nil
      if display != nil
        # The `w:` prefix keeps a source name such as `read` from defining a
        # C symbol the runtime links against.
        alias_name = "w:" + display
        if used[alias_name] == true
          alias_name = alias_name + " \[" + nm.slice(5, nm.size() - 5) + "\]"
        if used[alias_name] != true
          used[alias_name] = true
          lines[i] = "@\"" + escape_llvm_string(alias_name) + "\" = hidden alias i8, ptr @" + nm + "\n"
    i += 1
  lines

# The attribute text a function renders with: in a debug-frame build (base
# text carries the noinline suffix) a small leaf drops it. Shared with the
# parallel prepass so attribute-group ids are interned in the same order.
-> debug_frame_leaf_attr_text(f, base_attr_text)
  suffix = " noinline \"disable-tail-calls\"=\"true\""
  if f[:noinline] == true || f[:cold] == true || !base_attr_text.ends_with?(suffix)
    return base_attr_text
  if f[:alwaysinline] == true || f[:inlinehint] == true || ((f[:export_symbol] != nil || f[:raw_view_method] == true) && small_inlinehint_body?(f)) || small_leaf_function?(f)
    return base_attr_text.slice(0, base_attr_text.size() - suffix.size())
  base_attr_text

# A small straight-line or lightly branching body that calls nothing but the
# always-inline machine helpers.
-> small_leaf_function?(f)
  ok = f[:name] != "main" && f[:is_toplevel] != true && f[:blocks] != nil && f[:blocks].size() <= 12 && f[:embedded_ll] == nil
  count = 0
  bi = 0
  while ok && bi < f[:blocks].size()
    instrs = f[:blocks][bi][:instructions]
    ii = 0
    while ok && ii < instrs.size()
      inst = instrs[ii]
      op = wire_kind(inst)
      count += 1
      if count > 80
        ok = false
      elsif op in (:call_method_i64 :call_indirect_i64 :closure_new :call_direct_void :call_direct_ptr :call_direct_i128 :call_direct_i64_ptr1 :call_direct_void_ptr1)
        ok = false
      elsif op == :call_direct_i64
        nm = wire_get(inst, :name)
        if nm == nil || !(nm.starts_with?("__w_ta_bounds_check") || nm.starts_with?("__w_bit_") || nm.starts_with?("__w_raw_") || nm.starts_with?("__w_ptr_") || nm in ("__w_cast_i64_fast" "__w_to_i64_fast" "__w_int_fast" "__w_num_to_f64_fast"))
          ok = false
      ii += 1
    bi += 1
  ok

# LLVM folds one shift into EOR. On Apple M3 Max the shifted EOR
# serializes two dependent shifts of a loop-carried value. Require
# register inputs for the XOR so the shifts can execute in parallel.
# Limit this to scalar feedback to leave vectorizable array maps alone.
-> emit_parallel_shifts?(out, code, j)
  return false if j < 3 || j + 1 >= code.size() || wire_kind(code[j]) != :xor_i64
  a = code[j - 2]
  b = code[j - 1]
  return false if wire_kind(a) != :shl_i64 || !(wire_kind(b) in (:ashr_i64 :lshr_i64))
  source = code[j - 3]
  return false if wire_kind(source) != :load_i64 || wire_get(a, :lhs) != wire_get(source, :temp) || wire_get(b, :lhs) != wire_get(a, :lhs)
  lhs = wire_get(a, :temp)
  rhs = wire_get(b, :temp)
  return false if wire_get(code[j], :lhs) != lhs || wire_get(code[j], :rhs) != rhs
  result = wire_get(code[j], :temp)
  current = result
  i = j + 1
  while i < code.size() && i <= j + 5
    ins = code[i]
    if wire_kind(ins) == :store_i64
      return false if wire_get(ins, :ptr) != wire_get(source, :ptr) || wire_get(ins, :value) != current
      out << result + " = call i64 asm \"eor ${0:x}, ${1:x}, ${2:x}\", \"=r,r,r\"(i64 " + lhs + ", i64 " + rhs + ")"
      return true
    if wire_kind(ins) != :load_i64
      return false if !(wire_kind(ins) in (:and_i64 :xor_i64 :or_i64)) || wire_get(ins, :lhs) != current
      current = wire_get(ins, :temp)
    i += 1
  false

-> emit_function(f, string_wvs, slab_info, used_ptr_ids, frame_pointers = false, host_fn_attrs = "", attr_groups = nil, arm64_target = true, windows_target = false, preserve_debug_frames = false, emit_blockaddress_sites = true)
  if f[:embedded_ll] != nil
    hel_id = 0
    if attr_groups != nil
      hel_id = function_attr_group_id(attr_groups, function_attr_text(frame_pointers, host_fn_attrs, false))
    return emit_embedded_ll_function(f, hel_id)
  if f[:embedded_asm] != nil
    return emit_embedded_asm_function(f)
  # What the calls of this function record of their source position: a block
  # address (true), a `!w.at` position (:rows) or nothing.
  sites = emit_blockaddress_sites
  sites = :rows if !sites && f[:call_sites] == true
  out = StringBuffer(4096)
  pool_globals = nil
  pool_id = 0
  enable_const_pool = string_wvs != nil && env("TUNGSTEN_CONST_ARRAY_LIT_POOL") != "0"
  ret_ty = f[:return_type]
  base_attr_text = function_attr_text(frame_pointers, host_fn_attrs, preserve_debug_frames)
  if attr_groups != nil
    function_attr_group_id(attr_groups, base_attr_text)
  attr_text = base_attr_text
  # Debug-frame builds keep every frame (noinline), except tiny leaf bodies
  # such as a clip or a 6-tap filter helper: inlining those is worth more
  # than their frame, which the caller's frame stands in for.
  attr_text = debug_frame_leaf_attr_text(f, attr_text)
  # Custom directives (`noinline!`, `inline!`, `alwaysinline!`, `cold!`) and
  # small export / raw-view inlinehint bodies get their own attribute group.
  attr_text = attr_text + custom_function_attr_suffix(f, attr_text)
  attr_id = nil
  if attr_groups != nil
    attr_id = function_attr_group_id(attr_groups, attr_text)
  out << "define "
  if f[:llvm_internal] == true
    out << "internal "
  if f[:call_conv] != nil && f[:call_conv] != ""
    out << f[:call_conv]
    out << " "
  out << ret_ty
  out << " @"
  out << f[:name]
  out << "("
  out << emit_param_signature(f)
  out << ")"
  if attr_id != nil
    out << " #"
    out << attr_id.to_s()
  else
    out << " "
    out << attr_text
  out << " {\n"

  # Entry block: allocas for all var slots, then instructions
  lbr = "\["
  rbr = "]"
  # Fused pre-scan for max method call arg count, setjmp volatile requirement,
  # and hidden exit-label phi redirects.
  max_mcall_argc = 0
  volatile_slots = false
  phi_label_redirects = {}
  bi = 0
  while bi < f[:blocks].size()
    blk = f[:blocks][bi]
    exit_label = blk[:label]
    instrs = blk[:instructions]
    ji = 0
    while ji < instrs.size()
      inst = instrs[ji]
      op = wire_kind(inst)
      if op == :setjmp
        vmap = f[:volatile_slot_map]
        if vmap == nil
          volatile_slots = true
        elsif vmap.size() > 0
          volatile_slots = vmap
      elsif op == :call_method_i64
        args = wire_get(inst, :args)
        if args != nil
          argc = wire_sequence_size(args)
          if argc >= 4 && argc > max_mcall_argc && !scalar_source_call?(inst) && !sym_idx_call?(inst) && !fast_builtin_call?(inst)
            max_mcall_argc = argc
      hidden = hidden_exit_label_for_inst(inst, arm64_target, emit_blockaddress_sites)
      if hidden != nil
        exit_label = hidden
      ji += 1
    if exit_label != blk[:label]
      phi_label_redirects[blk[:label]] = exit_label
    bi += 1

  fp_flags = f[:fp_flags]
  if fp_flags == nil
    fp_flags = ""
  parallel_shifts = arm64_target && wire_target[:llvm_apple_m3_max]
  direct_buffer_emit = env("TUNGSTEN_DIRECT_BUFFER_EMIT") != "0"
  if volatile_slots
    direct_buffer_emit = false

  # Emit all blocks — always emit entry block label so SSA phi nodes can reference it
  slots = f[:var_slots]
  slot_types = f[:var_slot_types]
  promoted = f[:promoted_vars]
  i = 0
  while i < f[:blocks].size()
    blk = f[:blocks][i]
    out << blk[:label]
    out << ":\n"
    # Entry block: emit allocas for non-promoted var slots
    if i == 0
      if slots != nil
        heap_slots = f[:heap_slot_names]
        slot_names = slots.keys()
        j = 0
        while j < slot_names.size()
          ptr = slots[slot_names[j]]
          if ptr.starts_with?("%v") && (promoted == nil || promoted[ptr] == nil)
            if heap_slots != nil && heap_slots[slot_names[j]] == true
              out << "  "
              out << ptr
              out << " = call ptr @w_closure_cell_new()\n"
            else
              slot_type = "i64"
              if slot_types != nil && slot_types[slot_names[j]] != nil
                slot_type = slot_types[slot_names[j]]
              out << "  "
              out << ptr
              out << " = alloca "
              out << slot_type
              if slot_type == "i128"
                out << ", align 16\n"
              else
                out << ", align 8\n"
          j += 1
      if max_mcall_argc > 0
        out << "  %__mcall_args = alloca i64, i32 "
        out << max_mcall_argc.to_s()
        out << ", align 8\n"
      if f[:name] == "main"
        if session_emitter[:setup] != nil
          out << "  call void @__tw.session.await()\n"
        out << "  call void @w_preflight()\n"
      if f[:name] == "main" && slab_info != nil && slab_info[:slab_entries].size() > 0
        out << "  call void @w_slab_init_static(ptr @__static_slab, i32 "
        out << slab_info[:total_slots].to_s()
        out << ")\n"
      if f[:name] == "main" && session_emitter[:setup] != nil
        out << "  call void @__tw.session.init()\n"
      if f[:registers_trace_tables] == true
        out << "  call void @w_trace_tables(ptr @__w_trace_tables)\n"
    # Emit instructions in block
    instrs = blk[:instructions]
    ninstrs = instrs.size()
    j = 0
    while j < ninstrs
      if enable_const_pool
        first_step = const_array_lit_step(instrs, j, ninstrs, string_wvs)
        if first_step != nil
          run_vals = [first_step[:val]]
          last_temp = first_step[:temp]
          cur_j = j + first_step[:step]
          expect_idx = first_step[:idx] + 1
          while cur_j < ninstrs
            next_step = const_array_lit_step(instrs, cur_j, ninstrs, string_wvs)
            if next_step == nil || next_step[:arr] != first_step[:arr] || next_step[:idx] != expect_idx
              break
            run_vals.push(next_step[:val])
            last_temp = next_step[:temp]
            cur_j = cur_j + next_step[:step]
            expect_idx = expect_idx + 1
          if run_vals.size() >= 8
            if pool_globals == nil
              pool_globals = StringBuffer(512)
            pool_sym = "@.arr_pool." + f[:name] + "." + pool_id.to_s()
            pool_id = pool_id + 1
            pool_globals << pool_sym
            pool_globals << " = private unnamed_addr constant "
            pool_globals << lbr
            pool_globals << run_vals.size().to_s()
            pool_globals << " x i64"
            pool_globals << rbr
            pool_globals << " "
            pool_globals << lbr
            rvi = 0
            while rvi < run_vals.size()
              if rvi > 0
                pool_globals << ", "
              pool_globals << "i64 "
              pool_globals << run_vals[rvi]
              rvi += 1
            pool_globals << rbr
            pool_globals << ", align 8\n"
            out << "  "
            out << last_temp
            out << " = call i64 @__w_array_lit_copy(i64 "
            out << first_step[:arr]
            out << ", i64 "
            out << first_step[:idx].to_s()
            out << ", ptr "
            out << pool_sym
            out << ", i64 "
            out << (run_vals.size() * 8).to_s()
            out << ")\n"
            j = cur_j
            next
      inst = instrs[j]
      if wire_kind(inst) in (:scope_push :scope_pop)
        j += 1
        next
      out << "  "
      if parallel_shifts && emit_parallel_shifts?(out, instrs, j)
        out << "\n"
        j += 1
        next
      if !direct_buffer_emit || !append_instruction_direct(out, inst, fp_flags, windows_target, phi_label_redirects, string_wvs, used_ptr_ids, sites)
        out << render_instruction(inst, string_wvs, used_ptr_ids, phi_label_redirects, fp_flags, arm64_target, windows_target, volatile_slots, sites)
      out << "\n"
      j += 1
    i += 1

  out << "}\n"
  if pool_globals != nil
    return pool_globals.to_s() + out.to_s()
  out.to_s()

-> emit_param_signature(f)
  parts = []
  # Extra params first (e.g. ptr %__captures for block functions)
  if f[:extra_params] != nil
    i = 0
    while i < f[:extra_params].size()
      ep = f[:extra_params][i]
      parts.push(ep[:type] + " " + ep[:name])
      i += 1
  # An embedded `ll` body is hand-written IR that names its parameters as
  # written in the .w source (`%a`); it mints no temporaries of its own for
  # them to collide with. Lowered bodies reference the llvm_param_reg names.
  verbatim = f[:embedded_ll] != nil
  ptys = f[:llvm_param_types]
  i = 0
  while i < f[:params].size()
    pty = (ptys != nil && i < ptys.size() && ptys[i] != nil) ? ptys[i] : "i64"
    if verbatim
      parts.push(pty + " %" + llvm_safe_name(f[:params][i]))
    else
      parts.push(pty + " " + llvm_param_reg(f[:params][i]))
    i += 1
  parts.join(", ")

# -- Instruction rendering --

-> render_guarded_i48(inst)
  bid = wire_get(inst, :block_id).to_s()
  t = wire_get(inst, :temp)
  ltag = t + ".ltag"
  lis_int = t + ".lisint"
  rtag = t + ".rtag"
  ris_int = t + ".risint"
  both_int = t + ".bothint"
  lhs_shl = t + ".lhs.shl"
  lhs_raw = t + ".lhs.raw"
  rhs_shl = t + ".rhs.shl"
  rhs_raw = t + ".rhs.raw"
  raw = t + ".raw"
  over = t + ".over"
  under = t + ".under"
  ovf = t + ".ovf"
  masked = t + ".masked"
  boxed = t + ".fast"
  slow = t + ".slow"
  out = StringBuffer(768)
  out << ltag + " = and i64 " + wire_get(inst, :lhs) + ", " + machine_i64_text(w_tag_mask) + "\n  "
  out << lis_int + " = icmp eq i64 " + ltag + ", " + machine_i64_text(w_tag_int) + "\n  "
  out << rtag + " = and i64 " + wire_get(inst, :rhs) + ", " + machine_i64_text(w_tag_mask) + "\n  "
  out << ris_int + " = icmp eq i64 " + rtag + ", " + machine_i64_text(w_tag_int) + "\n  "
  out << both_int + " = and i1 " + lis_int + ", " + ris_int + "\n  "
  out << "br i1 " + both_int + ", label %g.ok." + bid + ", label %g.rt." + bid + ", !prof !31411\n"
  out << "g.ok." + bid + ":\n  "
  out << lhs_shl + " = shl i64 " + wire_get(inst, :lhs) + ", 16\n  "
  out << lhs_raw + " = ashr i64 " + lhs_shl + ", 16\n  "
  out << rhs_shl + " = shl i64 " + wire_get(inst, :rhs) + ", 16\n  "
  out << rhs_raw + " = ashr i64 " + rhs_shl + ", 16\n  "

  op = wire_kind(inst)
  if op in (:add_i48_guarded :sub_i48_guarded)
    arith_op = "add"
    if op == :sub_i48_guarded
      arith_op = "sub"
    out << raw + " = " + arith_op + " i64 " + lhs_raw + ", " + rhs_raw + "\n  "
    out << over + " = icmp sgt i64 " + raw + ", 140737488355327\n  "
    out << under + " = icmp slt i64 " + raw + ", -140737488355328\n  "
    out << ovf + " = or i1 " + over + ", " + under + "\n  "
  else
    pair = t + ".pair"
    i64ovf = t + ".i64ovf"
    rovf = t + ".rovf"
    out << pair + " = call {i64, i1} @llvm.smul.with.overflow.i64(i64 " + lhs_raw + ", i64 " + rhs_raw + ")\n  "
    out << raw + " = extractvalue {i64, i1} " + pair + ", 0\n  "
    out << i64ovf + " = extractvalue {i64, i1} " + pair + ", 1\n  "
    out << over + " = icmp sgt i64 " + raw + ", 140737488355327\n  "
    out << under + " = icmp slt i64 " + raw + ", -140737488355328\n  "
    out << rovf + " = or i1 " + over + ", " + under + "\n  "
    out << ovf + " = or i1 " + i64ovf + ", " + rovf + "\n  "

  # inverted operand order: the UNLIKELY target is first here, so swap the
  # weights by listing the likely count second.
  out << "br i1 " + ovf + ", label %g.rt." + bid + ", label %g.box." + bid + ", !prof !31412\n"
  out << "g.box." + bid + ":\n  "
  out << masked + " = and i64 " + raw + ", " + machine_i64_text(w_payload_mask) + "\n  "
  out << boxed + " = or i64 " + masked + ", " + machine_i64_text(w_tag_int) + "\n  "
  out << "br label %g.done." + bid + "\n"
  out << "g.rt." + bid + ":\n  "
  # `Math.trap` mode: the slow (overflow / non-int-operand) path aborts via
  # the LLVM trap intrinsic instead of calling the BigInt-promoting runtime.
  # g.rt terminates with `unreachable`, so g.done has the single g.box
  # predecessor and its phi has one incoming value.
  if wire_get(inst, :trap) == true
    out << "call void @llvm.trap()\n  "
    out << "unreachable\n"
    out << "g.done." + bid + ":\n  "
    out << t + " = phi i64 \[" + boxed + ", %g.box." + bid + "]"
  else
    # cold sinks the fallback out of the loop body; preserve_mostcc
    # additionally keeps caller-saved registers live across the call so
    # the inline-int phase's loop state never spills. The convention is
    # applied ONLY to the mut entries — they have no other IR callsites,
    # while w_add/w_sub/w_mul are called plain-CC all over the module and
    # a declaration/callsite mismatch is UB. Their C definitions carry
    # __attribute__((preserve_most)) to match.
    cc = ""
    if wire_get(inst, :rt_fallback) in ("w_bigint_add_mut" "w_bigint_sub_mut" "w_bigint_mul_mut" "w_bigint_div_mut" "w_bigint_mod_mut" "w_bigint_and_mut" "w_bigint_or_mut" "w_bigint_xor_mut" "w_bigint_shl_mut" "w_bigint_shr_mut")
      cc = "preserve_mostcc "
    out << slow + " = call " + cc + "i64 @" + wire_get(inst, :rt_fallback) + "(i64 " + wire_get(inst, :lhs) + ", i64 " + wire_get(inst, :rhs) + ") cold\n  "
    out << "br label %g.done." + bid + "\n"
    out << "g.done." + bid + ":\n  "
    out << t + " = phi i64 \[" + boxed + ", %g.box." + bid + "], \[" + slow + ", %g.rt." + bid + "]"
  out.to_s()
