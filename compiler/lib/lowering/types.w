# Lowering / types — pure type predicates, dispatch keys, and lookup
# tables. Depends on `pass_registry.w`. Imports no other lowering
# worker modules.
#
# This file deliberately has no `use` directives: from
# `compiler/lib/lowering/`, `use wire` would resolve to
# `compiler/lib/lowering/wire.w` rather than the real file. All names
# referenced here live in the flat top-level namespace once
# lowering.w's worker imports are merged.

# ccall_nobox helpers that return an already-boxed WValue (slab node
# handles, slot loads, sparse-store reads) rather than a raw machine int.
# Two consumers must agree on this list:
#   - lower_call's ccall_nobox result typing (lowering/calls.w): tagging
#     these :raw_int would have downstream storage nanbox the result,
#     clobbering the tag bits (the 0xFFFA trap).
#   - infer_type's ccall_nobox branch (lowering.w): typing these :i64
#     poisons fn return inference for any function whose tail expression
#     is one of these calls — ast_get's sparse tail made every
#     `ast_get(...).each` chain lower as a machine-int receiver and
#     corrupt the WValue.
-> ccall_nobox_returns_wvalue?(fn_name)
  # WIRE helpers are deliberately absent. Their C ABI returns raw WValue bits,
  # and wire.w puts the `wvalue_from_bits` boundary at each value-returning
  # call site. Classifying those ccalls as boxed here makes that boundary try
  # to unbox a packed handle as an Int in the next self-host generation.
  fn_name in ("w_node_alloc" "w_node_field_load" "w_node_singleton" "w_ast_bool_cached" "w_node_inline_payload" "w_make_token_extern" "w_location_file" "w_location_file_offset" "w_ast_sparse_set" "w_ast_sparse_get" "w_ast_sparse_copy" "w_ast_analysis_set" "w_ast_analysis_get" "w_ast_ivar_offsets_set" "w_ast_ivar_offsets_get" "w_ast_ivar_count_set" "w_ast_ivar_count_get" "w_ast_intern_node" "w_ast_intern_str_of" "w_ast_freeze_if_array" "w_ast_body_builder_new" "w_ast_body_builder_push" "w_ast_body_builder_finish" "w_body_arena_get")

# -- Operator maps --

-> init_op_map
  m = {}

  # + and - route through private alwaysinline IR wrappers (emitter.w
  # arith_fast_helper_ir), mirroring the comparison helpers below: the
  # both-inline-Int case folds to payload add/sub + an i48 fit check at
  # every call site; overflow and every non-int operand (floats, BigInts,
  # strings, user + overloads) tail-call the runtime op, which stays the
  # semantic authority (BigInt promotion included). `@pos += 1` and
  # friends were full w_add calls.
  m[:PLUS]      = "__w_add_fast"
  m[:MINUS]     = "__w_sub_fast"
  m[:STAR]      = "__w_mul_fast"
  m[:POW]       = "w_pow"
  m[:SLASH]     = "__w_div_fast"
  m[:PERCENT]   = "__w_mod_fast"
  # Comparisons route through private alwaysinline IR wrappers (emitter.w
  # cmp_fast_helper_ir): the both-immediate-Int case folds to an inline
  # icmp at every call site, everything else tail-calls the runtime op.
  m[:EQ]        = "__w_eq_fast"
  m[:NEQ]       = "__w_neq_fast"
  m[:APPROX]    = "w_approx_eq"
  m[:LT]        = "__w_lt_fast"
  m[:GT]        = "__w_gt_fast"
  m[:LTE]       = "__w_lte_fast"
  m[:GTE]       = "__w_gte_fast"
  m[:AMPERSAND] = "__w_band_fast"
  m[:PIPE]      = "__w_bor_fast"
  m[:CARET]     = "__w_bxor_fast"
  m[:LSHIFT]    = "__w_shl_fast"
  m[:RSHIFT]    = "__w_shr_fast"
  m

builtin_runtime_classes = ["Socket", "Response", "TLS", "StringBuffer", "StandardError", "Tungsten:AST:Node"]
-> type_dispatch_key(class_name)
  case class_name
    "Atomic"        => 0x01 # promoted to W_SUBTAG_ATOMIC
    "Thread"        => 0x81 # 0x80 | W_TYPE_THREAD
    "Channel"       => 0x84 # 0x80 | W_TYPE_CHANNEL
    "Mutex"         => 0x82 # 0x80 | W_TYPE_MUTEX
    "Hash"          => 0x05
    "Closure"       => 0x06
    "Range"         => 0x08
    "Array"         => 0x0A
    "StringBuffer"  => 0x0B # promoted to W_SUBTAG_STRBUF
    "Class"         => 0x0C
    "UUID"          => 0x0D
    # TypedArray collapsed into Array (single subtag 0x0A); the
    # tier is now distinguished by the `ebits` byte, not the subtag.
    "TypedArray"    => 0x0A
    "ByteArray"     => 0x0A # ByteArray is WArray<u8>
    "BoolArray"     => 0x0A # BoolArray is WArray<u1>
    "BigArray"      => 0x92 # 0x80 | W_TYPE_BIG_ARRAY (18)
    "Mmap"          => 0x91 # 0x80 | W_TYPE_MMAP (17)
    "SmallArray"    => 0x09 # own subtag (W_SUBTAG_SMALL_ARRAY); no type byte
    "BigInt"        => 0x02 # historical dispatch key; the VALUE now rides
                            # the top-level 0xFFFB tag and
                            # w_dispatch_key maps it back to 0x02, keeping
                            # this table, every IC, and
                            # class_uses_implicit_type_byte? (key < 0x80)
                            # unchanged across the encoding move
    "Error"         => 0x93 # 0x80 | W_TYPE_ERROR (19)
    "IPv6"          => 0x86 # 0x80 | W_TYPE_IPV6 (6)
    "Mac"           => 0x85 # 0x80 | W_TYPE_MAC (5)
    "Encoded"       => 0x88 # 0x80 | W_TYPE_ENCODED (8)
    # Runtime w_dispatch_key gives nil a nonzero identity because key 0 is
    # reserved for empty/in-flight inline caches.
    "Nil"           => 0xF0
    "Float"         => 0xFF
    # Packed and heap domain numerics share the physical 0xFFFD tag, but their
    # method-cache identities are distinct. runtime.c's w_dispatch_key uses
    # these same semantic keys so an erased Decimal/Quantity call site cannot
    # reuse the other representation's cached handler.
    "Decimal"       => 0xFD
    "Quantity"      => 0xC1
    "String"        => 0xF9
    "Int"           => 0xFA
    "Instant"       => 0xF8
    # W_TAG_CHAR subtypes — runtime's w_dispatch_key returns 0xD0|subtype
    # when v >> 48 == 0xFFFC so each lexical kind can register its own
    # class. The Token + Slice slots back the source-driven AST migration;
    # LexChar remains free for an explicit class binding later.
    "Token"          => 0xD0
    "Char"           => 0xD3
    # W_PACKED subtypes — runtime's w_dispatch_key returns 0xE0|subtype
    # when v >> 48 == 0xFFFE so each packed kind can register its own class.
    "Color"          => 0xE0
    "Rational"       => 0xE2
    "Tungsten:AST:Node"      => 0xE3
    "Date"          => 0xE4
    "IPv4"          => 0xE5
    "Tungsten:AST:Body"      => 0xE6
    "MAC"           => 0x85
    "Mac"           => 0x85
    => nil

# Body of the accessor a `- data` block auto-creates for one field, or nil
# when no accessor should exist at all.
#
# For an ordinary class the data block IS the object's storage, so the field
# reads back as the matching ivar. For a class that maps to a NATIVE runtime
# layout (type_dispatch_key — Hash, Array, StringBuffer, …) the block only
# MIRRORS a C header: the receiver is a packed or heap primitive, never a
# WObject, so an `@field` load dies inside w_ivar_get_wv's as_object check —
# that is the "runtime error: expected object" from `{a: 1}.count`, where
# Hash's generated `count` getter shadows Enumerable#count. Read the header
# field through the same `$field` view load core's hand-written accessors use
# (core/hash.w's `-> size` is literally `$count`).
#
# Non-scalar fields on a native class get NO accessor: the view load is a raw
# scalar read, so a pointer or fixed-array field (`* w64[] keys`, `u8[2] _pad`)
# has no meaningful public value, and those names belong to the runtime's own
# handlers (Hash#keys, Hash#values). collect_view_fields still records every
# field, so `$keys` inside a core method is unaffected. Mirrors the
# interpreter's data_field arm (dispatch_method / native_data_field_supported?).
-> data_field_getter_body(class_name, field_name, field_type, is_raw_view = false)
  if !is_raw_view && type_dispatch_key(class_name) == nil
    return Tungsten:AST:Ivar.new("@" + field_name)
  if field_type == nil
    return nil
  ft = "" + field_type
  if ft.include?("\[") || (!is_raw_view && ft.starts_with?("*"))
    return nil
  Tungsten:AST:ViewField.new(field_name)

-> mark_builtin_class_used(mod, name)
  builtin_names = mod[:builtin_class_names]
  if builtin_names == nil || builtin_names[name] != true
    return false

  existing = mod[:known_classes][name]
  # A user-declared class (AST class_def node) takes precedence: don't
  # mark this name as a builtin if the user already declared it.
  if is_ast_node?(existing)
    return false
  if existing != nil && existing[:builtin] != true
    return false

  mod[:used_builtin_classes][name] = true
  if existing == nil
    mod[:known_classes][name] = {name: name, body: nil, superclass: nil, builtin: true}
  true

# Names that we treat as impure (allocators, syscalls, mutators) when
# they appear as the first arg of a `ccall(...)`. Memoization-suppression
# uses this so a fn whose body is just a ccall to one of these doesn't
# get registered as pure (which would alias every call to the same
# cached return value — see Metal dispatch_n smoke).
-> init_known_impure_ccall_targets
  # IMPORTANT: this list is consulted by fn_body_calls_impure_ccall?
  # to decide whether a `fn` whose body is `ccall(...)` may be memoized.
  # If a ccall is NOT listed here, the compiler treats it as pure and
  # caches the result across identical-argument calls. That cache-collapse
  # silently aliases independent allocations to the same memory.
  #
  # Allowlist-by-mistake-of-omission: 2026-06-05 incident — `w_array_new_aligned`
  # wasn't listed, so `fn f64_array(n) = ccall("w_array_new_aligned", -64, n)`
  # got memoized; two callers of f64_array(N) received the SAME pointer.
  #
  # Architectural follow-up: switch this from deny-list to allowlist,
  # i.e. only known-pure ccalls (like `w_str_concat`) are eligible for
  # memoization; everything else (allocators, IO, mutations, anything
  # that creates an Obj-C object, anything that returns a fresh resource)
  # is impure by default. Pending compiler refactor.
  m = {}
  # ---- typed-array allocators / wrappers ----
  m["w_array_new_aligned"] = true       # mmap-backed allocator
  m["w_array_new"] = true                # bumps an arena
  m["w_ipv6_storage_clone"] = true       # allocates a WNetAddr clone
  m["w_ipv6_storage_from_words"] = true  # allocates a WNetAddr from four u32 words
  m["w_array_dup"] = true                # returns a distinct, mutable header
  m["w_array_dup_cow"] = true
  m["w_array_expose"] = true             # detaches and pins the backing
  m["w_array_view_raw"] = true           # builds a new view wrapper
  m["w_array_as_metal_buffer"] = true    # creates an MTLBuffer wrap

  # ---- BLAS / LAPACK / FFT bridges (write to caller's C buffer) ----
  m["w_blas_sgemm_nn"] = true
  m["w_blas_dgemm_nn"] = true
  m["w_blas_sgemm_view"] = true
  m["w_blas_dgemm_view"] = true
  m["w_blas_sgemm_view_scaled"] = true
  m["w_blas_dgemm_view_scaled"] = true
  m["w_array_memmove_f64"] = true
  m["w_blas_dgesv"] = true
  m["w_blas_dpotrf"] = true
  m["w_blas_fft_f32"] = true
  m["w_blas_sum_f32"] = true
  m["w_blas_reduce_view"] = true
  m["w_blas_reduce_last"] = true
  m["w_blas_dot_f32"] = true
  m["w_blas_sumsq_f32"] = true
  m["w_blas_vsin_f32"] = true
  m["w_blas_vcos_f32"] = true
  m["w_blas_vexp_f32"] = true
  m["w_blas_vtanh_f32"] = true
  m["w_blas_vlog_f32"] = true
  m["w_blas_vsqrt_f32"] = true
  m["w_blas_unary_view"] = true
  m["w_blas_saxpy"] = true
  m["w_blas_sgemv_n"] = true
  m["w_blas_dot_f64"] = true
  m["w_blas_norm_f64"] = true
  m["w_blas_daxpy"] = true
  m["w_blas_dgemv_n"] = true
  m["w_blas_dscal"] = true
  m["w_blas_dsymv_upper"] = true
  m["w_blas_dsyrk_upper"] = true
  m["w_blas_dtrsm_left_lower"] = true
  m["w_blas_dgetrf_rowmajor"] = true
  m["w_blas_dgetrs_rowmajor"] = true
  m["w_blas_dgetrs_many_rowmajor"] = true
  m["w_blas_dpotrf_lower"] = true
  m["w_blas_dpotrs_rowmajor"] = true
  m["w_blas_dgeqrf_qr"] = true
  m["w_blas_dgeqrf_factor"] = true
  m["w_blas_dgeqrf_solve"] = true
  m["w_blas_dsyev_values"] = true
  m["w_blas_dgesdd_values"] = true
  m["w_blas_dgesdd_thin"] = true
  m["w_blas_dgelsy"] = true
  m["w_blas_vadd_f32"] = true
  m["w_blas_vmul_f32"] = true
  m["w_blas_vsmul_f32"] = true
  m["w_blas_vfill_f32"] = true
  m["w_mat4_mul_f32"] = true
  m["w_vec4_add_f32"] = true
  m["w_vec4_mul_f32"] = true
  m["w_vec4_dot_f32"] = true

  m["w_sparse_spmv_f32"] = true
  m["w_sparse_solve_qr_f64"] = true
  m["w_sparse_solve_chol_f64"] = true

  m["w_sci_fits_f32_be"] = true
  m["w_sci_mat_level5_ok"] = true
  m["w_sci_hdf5_superblock"] = true
  m["w_sci_hdf5_write_f32_1d"] = true
  m["w_sci_hdf5_read_f32_1d"] = true
  m["w_sci_netcdf_write_f32_1d"] = true
  m["w_sci_netcdf_read_f32_1d"] = true
  m["w_sci_zarr_read_f32_1d"] = true
  m["w_sci_zarr_write_f32_1d"] = true
  m["w_sci_parquet_read_f32"] = true
  m["w_sci_parquet_write_f32"] = true
  m["w_sci_hdf5_read_named"] = true
  m["w_sci_hdf5_list"] = true
  m["w_sci_hdf5_write_datasets"] = true
  m["w_tensor_zeros_f32"] = true
  m["w_tensor_at_f32"] = true
  m["w_tensor_set_f32"] = true
  m["w_tensor_shape"] = true
  m["w_tensor_rank"] = true
  m["w_tensor_view_f32"] = true
  m["w_tensor_slice0_f32"] = true

  # ---- CUDA host bridge ----
  m["w_cuda_available"] = true
  m["w_cuda_device_count"] = true
  m["w_cuda_malloc"] = true
  m["w_cuda_free"] = true
  m["w_cuda_memcpy_h2d"] = true
  m["w_cuda_memcpy_d2h"] = true
  m["w_cuda_synchronize"] = true
  m["w_cuda_device_name"] = true
  m["w_cuda_launch"] = true

  # ---- MLX bridges (graph nodes / GPU dispatches with side effects) ----
  m["w_mlx_sgemm_nn"] = true
  m["w_mlx_sgemm_nn_no_readback"] = true
  m["w_mlx_sgemm_batch"] = true
  m["w_mlx_dgemm_nn"] = true
  m["w_mlx_hgemm_nn"] = true
  m["w_mlx_bgemm_nn"] = true
  m["w_f32_to_bf16_array"] = true
  m["w_f32_to_f16_array"] = true
  m["w_mlxb_load_safetensors"] = true
  m["w_mlxb_quantized_matmul_nvfp4"] = true
  m["w_mlxb_tensor_count"] = true
  m["w_mlx_add_f32"] = true
  m["w_mlx_mul_f32"] = true
  m["w_mlx_sub_f32"] = true
  m["w_mlx_div_f32"] = true
  m["w_mlx_exp_f32"] = true
  m["w_mlx_log_f32"] = true
  m["w_mlx_sqrt_f32"] = true
  m["w_mlx_tanh_f32"] = true
  m["w_mlx_sum_f32"] = true
  m["w_mlx_max_f32"] = true
  m["w_mlx_softmax_rows_f32"] = true
  m["w_mlx_fft_f32"] = true
  m["w_mlx_random_uniform_f32"] = true
  m["w_mlx_random_normal_f32"] = true
  m["w_mlx_eval"] = true
  m["w_mlx_compile_begin"] = true
  m["w_mlx_compile_end"] = true

  # ---- MPS / MPSGraph bridges ----
  m["w_mps_sgemm_nn"] = true
  m["w_mps_sgemm_batch"] = true
  m["w_mpsg_sgemm_nn"] = true
  m["w_mpsg_sgemm_batch"] = true

  # ---- Metal compute bridge ----
  m["w_metal_device_default"] = true
  m["w_metal_buffer_new"] = true
  m["w_metal_buffer_length"] = true
  m["w_metal_buffer_write_f32"] = true
  m["w_metal_buffer_write_i32"] = true
  m["w_metal_buffer_write_f16"] = true
  m["w_metal_buffer_read_f32"] = true
  m["w_metal_buffer_read_i32"] = true
  m["w_metal_buffer_read_f16"] = true
  m["w_metal_compile_source"] = true
  m["w_metal_compile_source_opts"] = true
  m["w_metal_library_from_file"] = true
  m["w_metal_pipeline_for"] = true
  m["w_metal_queue_new"] = true
  m["w_metal_dispatch1"] = true
  m["w_metal_dispatch_n"] = true
  m["w_metal_dispatch_groups"] = true
  m["w_metal_batch_begin"] = true
  m["w_metal_batch_commit"] = true
  m["w_metal_batch_commit_ms"] = true
  m["w_metal_batch_commit_async"] = true
  m["w_metal_command_buffer_wait"] = true
  m["w_metal_batch_begin_concurrent"] = true
  m["w_metal_batch_barrier"] = true
  m["w_metal_set_threadgroup_memory"] = true
  m["w_metal_pipeline_for_with_int_constants"] = true
  m["w_metal_binary_archive_new"] = true
  m["w_metal_batch_barrier_resources"] = true
  m["w_metal_buffer_write_from_mmap"] = true
  m["w_metal_fp8_e4m3_gather_rows"] = true

  # Atomics are observable synchronization operations. Loads cannot be folded
  # or reordered as pure calls, and writes/RMWs must never be eliminated.
  m["w_atomic_get"] = true
  m["w_atomic_set"] = true
  m["w_atomic_exchange"] = true
  m["w_atomic_add"] = true
  m["w_atomic_fetch_sub"] = true
  m["w_atomic_cas"] = true
  m["w_atomic_increment"] = true
  m["w_atomic_decrement"] = true
  m["w_setenv"] = true
  m["w_unsetenv"] = true
  m["w_env_keys"] = true
  m["w_env_to_h"] = true

  # ---- Crypto / UUID helpers that allocate mutable data or use entropy/time ----
  m["w_crypto_random_bytes"] = true
  m["w_crypto_md5_bytes"] = true
  m["w_crypto_sha1_bytes"] = true
  m["w_crypto_sha224_bytes"] = true
  m["w_crypto_sha256_bytes"] = true
  m["w_crypto_sha384_bytes"] = true
  m["w_crypto_sha512_bytes"] = true
  m["w_crypto_sha512_224_bytes"] = true
  m["w_crypto_sha512_256_bytes"] = true
  m["w_crypto_sha3_bytes"] = true
  m["w_crypto_shake_bytes"] = true
  # complex-array kernels allocate fresh result buffers
  m["w_carr_mul_f64"] = true
  m["w_carr_conj_dot_f64"] = true
  m["w_carr_scale_f64"] = true
  m["w_crypto_aes_gcm_seal"] = true
  m["w_crypto_aes_gcm_open"] = true
  m["w_uuid_v1"] = true
  m["w_uuid_v2"] = true
  m["w_uuid_v4"] = true
  m["w_uuid_v6"] = true
  m["w_uuid_v7"] = true
  m["w_uuid_v8"] = true

  m["w_q8_split_blocks"] = true
  m["w_q8_dequant_row"] = true

  # Garbage collector control and statistics (observable runtime state/effects)
  m["w_gc_enable"] = true
  m["w_gc_disable"] = true
  m["w_gc_enabled_p"] = true
  m["w_gc_tracking_p"] = true
  m["w_gc_start"] = true
  m["w_gc_minor"] = true
  m["w_gc_major"] = true
  m["w_gc_wait_sweep"] = true
  m["w_gc_keep"] = true
  m["w_gc_keep_all"] = true
  m["w_gc_count"] = true
  m["w_gc_stats"] = true
  m["w_gc_young_threshold_get"] = true
  m["w_gc_young_threshold_set"] = true
  m["w_gc_old_threshold_get"] = true
  m["w_gc_old_threshold_set"] = true
  m

known_impure_ccall_targets = init_known_impure_ccall_targets()

-> is_known_impure_ccall_target?(name)
  known_impure_ccall_targets[name] == true

-> fn_body_calls_impure_ccall?(node)
  if node == nil
    return false
  node_type = type(node)
  if node_type == "Array"
    i = 0
    while i < node.size()
      if fn_body_calls_impure_ccall?(node[i])
        return true
      i += 1
    return false
  # Slab-AST nodes report type() == "Unknown", not "Hash" — the legacy
  # `type(node) != "Hash"` guard here silently rejected every node post-slab
  # migration, making this whole impure-ccall detection a no-op (so impure
  # `fn` wrappers like metal_buffer_read_f32 got memoized → stale reads). Use
  # the canonical node test instead.
  if !is_ast_node?(node)
    return false

  t = ast_kind(node)
  if t == :var || t == :int || t == :string || t == :symbol || t == :nil_lit || t == :bool || t == :ivar || t == :gvar || t == :cvar || t == :class_ref || t == :self_ref || t == :float || t == :char
    return false
  if t in (:fastmath_block :strictmath_block :overflow_block)
    return fn_body_calls_impure_ccall?(node[:body])

  case t
  when :call
    if node.receiver == nil && node.name in ("ll" "asm" "stack_alloc" "ccall_nobox" "ccall_rawargs" "raw_malloc" "raw_calloc" "raw_realloc" "raw_free" "raw_memcpy" "raw_memmove" "raw_memset" "raw_load_u8" "raw_load_i8" "raw_load_u16" "raw_load_i16" "raw_load_u32" "raw_load_i32" "raw_load_u64" "raw_load_f32" "raw_load_f64" "ptr_load_u16" "ptr_load_u32" "ptr_load_u64" "raw_store_u8" "raw_store_u16" "raw_store_u32" "raw_store_u64" "raw_store_f32" "raw_store_f64" "ptr_store_u16" "ptr_store_u32" "ptr_store_u64" "raw_atomic_load_u32" "raw_atomic_store_u32" "raw_atomic_load_u64" "raw_atomic_store_u64" "raw_atomic_cas_u64" "raw_atomic_fetch_add_u64")
      return true
    if node.receiver != nil && is_ast_node?(node.receiver) && ast_kind(node.receiver) == :class_ref && node.receiver.name == "Tungsten" && node.name == "export!"
      return true
    if node.name == "ccall" && node.args != nil && node.args.size() >= 1
      target = node.args[0]
      if target != nil && ast_kind(target) == :string && is_known_impure_ccall_target?(target.value)
        return true
    if fn_body_calls_impure_ccall?(node.receiver)
      return true
    if fn_body_calls_impure_ccall?(node.args)
      return true
    if fn_body_calls_impure_ccall?(node.block)
      return true

  when :program
    return fn_body_calls_impure_ccall?(node.expressions)

  when :array
    return fn_body_calls_impure_ccall?(node.elements)

  when :hash_literal
    return fn_body_calls_impure_ccall?(node.entries)

  when :string_interp, :byte_array_interp
    return fn_body_calls_impure_ccall?(node.parts)

  when :typed_array_new, :typed_array, :view_access
    return fn_body_calls_impure_ccall?(node.size) || fn_body_calls_impure_ccall?(node.index)

  when :assign, :compound_assign
    return fn_body_calls_impure_ccall?(node.target) || fn_body_calls_impure_ccall?(node.value)

  when :multi_assign
    return fn_body_calls_impure_ccall?(node.targets) || fn_body_calls_impure_ccall?(node.value)

  when :binary_op, :and, :or, :target_and, :target_or
    return fn_body_calls_impure_ccall?(node.left) || fn_body_calls_impure_ccall?(node.right)

  when :unary_op, :not
    return fn_body_calls_impure_ccall?(node.operand)

  when :target_not
    return fn_body_calls_impure_ccall?(node.expression)

  when :in_test
    return fn_body_calls_impure_ccall?(node.lhs) || fn_body_calls_impure_ccall?(node.elements)

  when :passthrough
    return fn_body_calls_impure_ccall?(node.expression) || fn_body_calls_impure_ccall?(node.value)

  when :type_ascription
    return fn_body_calls_impure_ccall?(node.expression)

  when :range
    return fn_body_calls_impure_ccall?(node.from) || fn_body_calls_impure_ccall?(node.to)

  when :if
    if fn_body_calls_impure_ccall?(node.condition)
      return true
    if fn_body_calls_impure_ccall?(node.then_body)
      return true
    if fn_body_calls_impure_ccall?(node.elsif_clauses)
      return true
    return fn_body_calls_impure_ccall?(node.else_body)

  when :while
    return fn_body_calls_impure_ccall?(node.condition) || fn_body_calls_impure_ccall?(node.body)

  when :with, :parallel_with
    return fn_body_calls_impure_ccall?(node.bindings) || fn_body_calls_impure_ccall?(node.body)

  when :case
    return fn_body_calls_impure_ccall?(node.whens) || fn_body_calls_impure_ccall?(node.else_body)

  when :when
    return fn_body_calls_impure_ccall?(node.conditions) || fn_body_calls_impure_ccall?(node.body)

  when :case_value
    if fn_body_calls_impure_ccall?(node.subject)
      return true
    if fn_body_calls_impure_ccall?(node.arms)
      return true
    return fn_body_calls_impure_ccall?(node.else_body)

  when :case_arm
    if fn_body_calls_impure_ccall?(node.pattern)
      return true
    if fn_body_calls_impure_ccall?(node.guard)
      return true
    return fn_body_calls_impure_ccall?(node.body)

  when :safe_nav
    if fn_body_calls_impure_ccall?(node.receiver)
      return true
    if fn_body_calls_impure_ccall?(node.args)
      return true
    return fn_body_calls_impure_ccall?(node.block)

  when :rescue_expr
    return fn_body_calls_impure_ccall?(node.body) || fn_body_calls_impure_ccall?(node.fallback)

  when :puts
    vals = node.value
    i = 0
    while i < vals.size()
      if fn_body_calls_impure_ccall?(vals[i])
        return true
      i += 1
    return false

  when :return, :next, :print, :raise, :recase
    return fn_body_calls_impure_ccall?(node.value)

  when :class_def, :module_def, :trait_def
    return fn_body_calls_impure_ccall?(node.superclass) || fn_body_calls_impure_ccall?(node.body)

  when :method_def, :fn_def, :gpu_kernel_def
    return fn_body_calls_impure_ccall?(node.params) || fn_body_calls_impure_ccall?(node.body)

  when :param
    return fn_body_calls_impure_ccall?(node.default)

  when :block
    return fn_body_calls_impure_ccall?(node.params) || fn_body_calls_impure_ccall?(node.body)

  when :begin
    if fn_body_calls_impure_ccall?(node.body)
      return true
    if fn_body_calls_impure_ccall?(node.rescue_body)
      return true
    return fn_body_calls_impure_ccall?(node.ensure_body)

  when :yield, :super
    return fn_body_calls_impure_ccall?(node.args)

  when :go
    return fn_body_calls_impure_ccall?(node.body)

  when :schedule_def, :layout_def
    return fn_body_calls_impure_ccall?(node.directives)

  when :on_guard
    return fn_body_calls_impure_ccall?(node.predicate) || fn_body_calls_impure_ccall?(node.body)

  when :regex_match
    return fn_body_calls_impure_ccall?(node.regex) || fn_body_calls_impure_ccall?(node.subject)

  when :cidr_match
    return fn_body_calls_impure_ccall?(node.subject) || fn_body_calls_impure_ccall?(node.cidr)

  else
    false
  false

# A top-level `fn` is memoized, so direct ccall scanning is not enough: a
# pure-looking wrapper may call an ordinary top-level `->` helper which
# eventually reaches a mutating ccall. Build that closed, statically resolved
# call graph before body lowering, then propagate direct-ccall seeds back to
# every caller. Forward calls and recursive SCCs therefore get the same answer
# as source-ordered calls.
#
# Class calls and definitions nested under platform guards are intentionally
# outside this pass. Class `self` can select a descendant override at runtime,
# while guarded definitions have source-version replacement semantics. Both
# retain the existing direct-body ccall scan; transitive analysis should only
# be added with shared resolvers that exactly mirror those lowering rules.

-> memo_impurity_add_candidate(targets, name, key)
  list = targets[name]
  if list == nil
    list = []
    targets[name] = list
  list.push(key)
  nil

-> memo_impurity_add_record(records, order, key, node, memo_key, core_owned)
  if records[key] == nil
    order.push(key)
  records[key] = {
    key: key,
    node: node,
    memo_key: memo_key,
    core_owned: core_owned
  }
  nil

-> memo_impurity_collect_records(expressions)
  records = {}
  order = []
  i = 0
  while i < expressions.size()
    node = expressions[i]
    kind = ast_kind(node)
    if kind in (:method_def :fn_def)
      memo_key = nil
      if kind == :fn_def
        memo_key = method_call_key_for_def(node)
      key = "top|" + function_name_for_def(node)
      memo_impurity_add_record(records, order, key, node, memo_key, definition_from_core?(node))
    i += 1
  {records: records, order: order}

-> memo_impurity_candidate_maps(records, order)
  top = {}
  i = 0
  while i < order.size()
    key = order[i]
    record = records[key]
    node = record[:node]
    memo_impurity_add_candidate(top, node.name, key)
    i += 1
  {top: top, records: records}

-> memo_impurity_add_reverse_edges(mod, records, reverse, targets, caller_key)
  if targets == nil
    return nil
  i = 0
  while i < targets.size()
    target_key = targets[i]
    caller_record = records[caller_key]
    target_record = records[target_key]
    stable_core = mod[:protect_core] == true && mod[:core_reuse_contract] == :stable
    crosses_protected_core = stable_core && caller_record[:core_owned] == true && target_record[:core_owned] != true
    if !crosses_protected_core
      callers = reverse[target_key]
      if callers == nil
        callers = []
        reverse[target_key] = callers
      callers.push(caller_key)
    i += 1
  nil

-> memo_impurity_call_targets(call, maps)
  name = call.name
  if name == nil || name == "ccall" || call.receiver != nil
    return nil
  maps[:top][name]

-> memo_impurity_collect_reverse_edges(mod, record, node, maps, reverse)
  if node == nil
    return nil
  if type(node) == "Array"
    n_node = node.size()
    i = 0
    while i < n_node
      memo_impurity_collect_reverse_edges(mod, record, node[i], maps, reverse)
      i += 1
    return nil
  if !is_ast_node?(node)
    return nil
  kind = ast_kind(node)
  if kind in (:int :string :symbol :bool :nil_val :nil_lit :return_nil :float :char :ivar :cvar :gvar :self_ref :class_ref :break :param)
    return nil
  if kind == :call
    targets = memo_impurity_call_targets(node, maps)
    if targets != nil
      memo_impurity_add_reverse_edges(mod, maps[:records], reverse, targets, record[:key])
  elsif kind == :var
    # A bare zero-argument source call parses as Var. lower_var redirects it
    # to a matching known top-level function, so include the same name edge.
    # Local/parameter shadowing can over-declassify, but cannot hide impurity.
    vtargets = maps[:top][node.name]
    if vtargets != nil
      memo_impurity_add_reverse_edges(mod, maps[:records], reverse, vtargets, record[:key])
    return nil

  # A nested definition owns its own calls; do not attribute them to the
  # enclosing function.
  if kind in (:method_def :fn_def :class_def :module_def :trait_def)
    return nil

  # Schema-guided recursive value walk, matching program_index_walk_value.
  # ast_children flattens only ONE Array layer, so it loses calls nested in
  # pair containers such as elsif clauses, hash entries, with bindings, and
  # interpolation parts. Descend the raw child values instead.
  if ccall_nobox("w_is_node_extern", node) == 1
    kid = ccall_nobox("w_node_kind_extern", node)
    if kid == nil || kid < 1 || kid > KIND_MAX
      return nil
    offsets = slab_child_offsets_table[kid]
    if offsets == nil
      return nil
    n_off = offsets.size()
    i = 0
    while i < n_off
      memo_impurity_collect_reverse_edges(mod, record, ccall_nobox("w_node_field_load", node, offsets[i]), maps, reverse)
      i += 1
    return nil

  kid = kind_id_table[kind]
  if kid == nil
    if kind in (:fastmath_block :strictmath_block :overflow_block)
      memo_impurity_collect_reverse_edges(mod, record, node[:body], maps, reverse)
    return nil
  child_keys = slab_child_keys_table[kid]
  if child_keys == nil
    return nil
  i = 0
  while i < child_keys.size()
    memo_impurity_collect_reverse_edges(mod, record, ast_get(node, child_keys[i]), maps, reverse)
    i += 1
  nil

-> propagate_memo_impurity(mod, expressions)
  # Only memoized pure `fn` definitions consult `calls_impure_ccall` and
  # `known_pure_calls`/`fn_memo_tables`; skip the whole-program AST scan when
  # the module declares no memoized pure functions.
  if mod[:known_pure_calls].size() == 0 && mod[:fn_memo_tables].size() == 0
    return nil
  collected = memo_impurity_collect_records(expressions)
  records = collected[:records]
  order = collected[:order]
  stable_core = mod[:protect_core] == true && mod[:core_reuse_contract] == :stable
  has_non_core_fn = false
  if stable_core
    i = 0
    n_ord = order.size()
    while i < n_ord
      rec = records[order[i]]
      if rec[:memo_key] != nil && rec[:core_owned] != true
        has_non_core_fn = true
        break
      i += 1
  if stable_core && !has_non_core_fn
    # Protected Core functions cannot call user functions (`crosses_protected_core`),
    # and there are no user `fn` definitions to memoize. Restrict the scan to
    # Core records only.
    core_order = []
    i = 0
    n_ord = order.size()
    while i < n_ord
      k = order[i]
      if records[k][:core_owned] == true
        core_order.push(k)
      i += 1
    order = core_order
  maps = memo_impurity_candidate_maps(records, order)
  reverse = {}
  impure = {}
  queue = []

  i = 0
  while i < order.size()
    key = order[i]
    record = records[key]
    node = record[:node]
    direct_impure = false
    if record[:memo_key] != nil
      # register_top_level_defs already computed calls_impure_ccall for :fn_def
      direct_impure = node.calls_impure_ccall == true
    else
      direct_impure = fn_body_calls_impure_ccall?(node.body)
    if direct_impure
      impure[key] = true
      queue.push(key)
    memo_impurity_collect_reverse_edges(mod, record, node.body, maps, reverse)
    i += 1

  # Reverse reachability is a fixed point over the complete graph. A seeded
  # member of a recursive SCC therefore marks the whole SCC and all callers.
  head = 0
  while head < queue.size()
    callee = queue[head]
    callers = reverse[callee]
    if callers != nil
      j = 0
      while j < callers.size()
        caller = callers[j]
        if impure[caller] != true
          impure[caller] = true
          queue.push(caller)
        j += 1
    head += 1

  i = 0
  while i < order.size()
    key = order[i]
    record = records[key]
    reaches_impure = impure[key] == true
    record[:node].calls_impure_ccall = reaches_impure
    memo_key = record[:memo_key]
    if reaches_impure && memo_key != nil
      mod[:known_pure_calls].delete(memo_key)
      mod[:fn_memo_tables].delete(memo_key)
    i += 1
  nil

-> mark_builtin_runtime_class_uses(node, mod)
  if node == nil
    return

  node_type = type(node)
  if node_type == "Array"
    i = 0
    while i < node.size()
      mark_builtin_runtime_class_uses(node[i], mod)
      i += 1
    return

  if !is_ast_node?(node)
    return

  t = ast_kind(node)
  if t in (:fastmath_block :strictmath_block :overflow_block)
    mark_builtin_runtime_class_uses(node[:body], mod)
    return

  if t in (:var :class_ref)
    if t == :var && mod[:uses_argv] != true && node.name == "ARGV"
      mod[:uses_argv] = true
    name = node.name
    if mod[:builtin_class_names][name] == true
      mark_builtin_class_used(mod, name)
    return

  case t
  when :call
    if mod[:uses_argv] != true && node.receiver == nil && node.name == "argv"
      mod[:uses_argv] = true
    mark_builtin_runtime_class_uses(node.receiver, mod)
    mark_builtin_runtime_class_uses(node.args, mod)
    mark_builtin_runtime_class_uses(node.block, mod)

  when :program
    mark_builtin_runtime_class_uses(node.expressions, mod)

  when :array
    mark_builtin_runtime_class_uses(node.elements, mod)

  when :hash_literal
    mark_builtin_runtime_class_uses(node.entries, mod)

  when :string_interp, :byte_array_interp
    mark_builtin_runtime_class_uses(node.parts, mod)

  when :typed_array_new, :typed_array, :view_access
    mark_builtin_runtime_class_uses(node.size, mod)
    mark_builtin_runtime_class_uses(node.index, mod)

  when :assign, :compound_assign
    mark_builtin_runtime_class_uses(node.target, mod)
    mark_builtin_runtime_class_uses(node.value, mod)

  when :multi_assign
    mark_builtin_runtime_class_uses(node.targets, mod)
    mark_builtin_runtime_class_uses(node.value, mod)

  when :binary_op, :and, :or, :target_and, :target_or
    mark_builtin_runtime_class_uses(node.left, mod)
    mark_builtin_runtime_class_uses(node.right, mod)

  when :unary_op, :not
    mark_builtin_runtime_class_uses(node.operand, mod)

  when :target_not
    mark_builtin_runtime_class_uses(node.expression, mod)

  when :in_test
    mark_builtin_runtime_class_uses(node.lhs, mod)
    mark_builtin_runtime_class_uses(node.elements, mod)

  when :passthrough
    mark_builtin_runtime_class_uses(node.expression, mod)
    mark_builtin_runtime_class_uses(node.value, mod)

  when :type_ascription
    mark_builtin_runtime_class_uses(node.expression, mod)

  when :range
    mark_builtin_runtime_class_uses(node.from, mod)
    mark_builtin_runtime_class_uses(node.to, mod)

  when :if
    mark_builtin_runtime_class_uses(node.condition, mod)
    mark_builtin_runtime_class_uses(node.then_body, mod)
    mark_builtin_runtime_class_uses(node.elsif_clauses, mod)
    mark_builtin_runtime_class_uses(node.else_body, mod)

  when :while
    mark_builtin_runtime_class_uses(node.condition, mod)
    mark_builtin_runtime_class_uses(node.body, mod)

  when :with, :parallel_with
    mark_builtin_runtime_class_uses(node.bindings, mod)
    mark_builtin_runtime_class_uses(node.body, mod)

  when :case
    mark_builtin_runtime_class_uses(node.whens, mod)
    mark_builtin_runtime_class_uses(node.else_body, mod)

  when :when
    mark_builtin_runtime_class_uses(node.conditions, mod)
    mark_builtin_runtime_class_uses(node.body, mod)

  when :case_value
    mark_builtin_runtime_class_uses(node.subject, mod)
    mark_builtin_runtime_class_uses(node.arms, mod)
    mark_builtin_runtime_class_uses(node.else_body, mod)

  when :case_arm
    mark_builtin_runtime_class_uses(node.pattern, mod)
    mark_builtin_runtime_class_uses(node.guard, mod)
    mark_builtin_runtime_class_uses(node.body, mod)

  when :safe_nav
    mark_builtin_runtime_class_uses(node.receiver, mod)
    mark_builtin_runtime_class_uses(node.args, mod)
    mark_builtin_runtime_class_uses(node.block, mod)

  when :rescue_expr
    mark_builtin_runtime_class_uses(node.body, mod)
    mark_builtin_runtime_class_uses(node.fallback, mod)

  when :puts
    vals = node.value
    i = 0
    while i < vals.size()
      mark_builtin_runtime_class_uses(vals[i], mod)
      i += 1

  when :return, :next, :print, :raise, :recase
    mark_builtin_runtime_class_uses(node.value, mod)

  when :class_def, :module_def, :trait_def
    mark_builtin_runtime_class_uses(node.superclass, mod)
    mark_builtin_runtime_class_uses(node.body, mod)

  when :method_def, :fn_def, :gpu_kernel_def
    mark_builtin_runtime_class_uses(node.params, mod)
    mark_builtin_runtime_class_uses(node.body, mod)

  when :param
    mark_builtin_runtime_class_uses(node.default, mod)

  when :block
    mark_builtin_runtime_class_uses(node.params, mod)
    mark_builtin_runtime_class_uses(node.body, mod)

  when :begin
    mark_builtin_runtime_class_uses(node.body, mod)
    mark_builtin_runtime_class_uses(node.rescue_body, mod)
    mark_builtin_runtime_class_uses(node.ensure_body, mod)

  when :yield, :super
    mark_builtin_runtime_class_uses(node.args, mod)

  when :go
    mark_builtin_runtime_class_uses(node.body, mod)

  when :schedule_def, :layout_def
    mark_builtin_runtime_class_uses(node.directives, mod)

  when :on_guard
    mark_builtin_runtime_class_uses(node.predicate, mod)
    mark_builtin_runtime_class_uses(node.body, mod)

  when :regex_match
    mark_builtin_runtime_class_uses(node.regex, mod)
    mark_builtin_runtime_class_uses(node.subject, mod)

  when :cidr_match
    mark_builtin_runtime_class_uses(node.subject, mod)
    mark_builtin_runtime_class_uses(node.cidr, mod)

# Check if an int operation is safe to inline (no overflow risk).
# Bitwise ops are always safe. Arithmetic is only safe when one operand
# is a small literal (e.g., i + 1) that can't cause overflow.
# Find variables safe to keep unboxed through a while loop:
# must be :int in var_types, only modified via compound_assign, never full-assigned,
# and only use compound ops that cannot overflow the raw i64 slot representation.

# -- Type predicates --

-> is_int_expr?(node)
  if node == nil
    return false
  t = ast_kind(node)
  case t
  when :int
    return true
  when :var
    return true
  when :binary_op
    return is_int_expr?(node.left) && is_int_expr?(node.right)
  when :compound_assign
    return is_int_expr?(node.value)
  else
    false

-> is_i64_type(t)
  t in (:i64 :raw_i64 :raw_int)

-> is_u64_type(t)
  t in (:u64 :raw_u64)

-> is_i128_type(t)
  t in (:i128 :raw_i128)

-> is_u128_type(t)
  t in (:u128 :raw_u128)

-> is_machine_int128_type(t)
  is_i128_type(t) || is_u128_type(t)

-> is_machine_int_type(t)
  is_i64_type(t) || is_u64_type(t) || is_i128_type(t) || is_u128_type(t)

-> is_machine_int64_type(t)
  is_machine_int_type(t) && !is_machine_int128_type(t)

-> raw_machine_value_type(t)
  case t
  when :u64
    :raw_u64
  when :i128
    :raw_i128
  when :u128
    :raw_u128
  else
    :raw_i64

-> raw_value_machine_type(t)
  case t
  when :raw_int, :raw_i64
    :i64
  when :raw_u64
    :u64
  when :raw_i128
    :i128
  when :raw_u128
    :u128
  else
    nil

-> canonical_machine_int_type(t)
  raw_type = raw_value_machine_type(t)
  if raw_type != nil
    return raw_type
  if is_machine_int_type(t)
    return t
  if is_small_int_type(t)
    return t
  nil

-> is_integer_like_type(t)
  t in (:int :raw_int :raw_i64 :raw_u64 :u4 :u8 :u16 :u32 :i4 :i8 :i16 :i32 :char) || is_machine_int_type(t)

# `:char` is a narrow-int type representing an ASCII byte. It flows
# through arithmetic like `:u8` (same machine width, same zero-extend
# rules), but is kept distinct at the type level so downstream
# features (.to_s producing "A" instead of "65", char + int preserving
# char-ness) can dispatch on it.
-> is_small_int_type(t)
  t in (:u4 :u8 :u16 :u32 :i4 :i8 :i16 :i32 :char)

-> is_raw_int_storage_type(t)
  is_machine_int_type(t) || is_small_int_type(t)

# Opt-in auto-promoting BigInt accumulator type. Set by the `## big`
# (a.k.a. `## bigint` / `## bignum`) inline annotation. A :bigint var is
# deliberately NOT integer-like, NOT machine-int, NOT raw — so it is
# excluded from loop-var unboxing (find_unboxable_loop_vars) and its
# arithmetic flows through the boxed, bigint-PROMOTING runtime path
# (w_add/w_mul) every iteration instead of native silent-wrap mul_i64.
# This is the language-level opt-in: default int +/-/* stay fast native
# i64; `## big` keeps an accumulator (e.g. a factorial) exact.
-> is_bigint_type(t)
  t == :bigint

-> is_char_type(t)
  t == :char

-> int_element_typed_array?(t)
  t in (:typed_array_u4 :typed_array_i4 :typed_array_u8 :typed_array_i8 :typed_array_u16 :typed_array_i16 :typed_array_u32 :typed_array_i32 :typed_array_u64 :typed_array_i64)

-> is_typed_array_type?(t)
  t in (:typed_array :typed_array_bool :typed_array_u4 :typed_array_i4 :typed_array_u8 :typed_array_i8 :typed_array_u16 :typed_array_i16 :typed_array_u32 :typed_array_i32 :typed_array_u64 :typed_array_i64 :typed_array_f32 :typed_array_f64 :typed_array_f16 :typed_array_bf16 :typed_array_f8_e4m3 :typed_array_f8_e5m2 :typed_array_f4_e2m1 :typed_array_w64)

# Render a type symbol back in source spelling, for diagnostics. Accepts both
# the normalized internal form (`:typed_array_i32`) and the raw declared
# spelling a signature carries (`:"i32[]"`), so a message can put a call's
# inferred argument types and a definition's declared types side by side.
-> type_symbol_display(t)
  if t == nil
    return "?"
  s = "" + t.to_s()
  if s == "typed_array"
    return "Array"
  if s.size() > 12 && s.slice(0, 12) == "typed_array_"
    return s.slice(12, s.size() - 12) + "\[]"
  s

-> type_signature_display(types)
  if types == nil
    return ""
  out = ""
  i = 0
  while i < types.size()
    if i > 0
      out = out + ", "
    out = out + type_symbol_display(types[i])
    i += 1
  out

# Tier × ebits type symbols for the unified Array hierarchy.
# Recognized variants per tier: u4 i4 u8 i8 u16 i16 u32 i32 u64 i64 f32 f64
# w64 bf16 f8_e4m3 f8_e5m2 f4_e2m1. Monomorphization uses
# (tier, ebits) as the cache key for specialized method instances.
-> is_big_array_type?(t)
  t in (:big_array :big_array_u4 :big_array_i4 :big_array_u8 :big_array_i8 :big_array_u16 :big_array_i16 :big_array_u32 :big_array_i32 :big_array_u64 :big_array_i64 :big_array_f32 :big_array_f64 :big_array_w64 :big_array_f16 :big_array_bf16 :big_array_f8_e4m3 :big_array_f8_e5m2 :big_array_f4_e2m1)

-> is_small_array_type?(t)
  t in (:small_array :small_array_u4 :small_array_i4 :small_array_u8 :small_array_i8 :small_array_u16 :small_array_i16 :small_array_u32 :small_array_i32 :small_array_u64 :small_array_i64 :small_array_f32 :small_array_f64 :small_array_w64 :small_array_f16 :small_array_bf16 :small_array_f8_e4m3 :small_array_f8_e5m2 :small_array_f4_e2m1)

# Tier-agnostic predicate: matches anything in the WTypedArray / WBigArray /
# WSmallArray family. A future unification will collapse the Array tier into
# this one too. Used by lowering paths that don't care which tier they're
# operating on (e.g. monomorphic specialization detection only
# needs to know "this is some kind of typed array").
-> is_array_type?(t)
  t == :array || is_typed_array_type?(t) || is_big_array_type?(t) || is_small_array_type?(t)

# Map an array variant type back to the source class name whose
# user-defined methods get specialized for that variant. Unification collapsed
# typed-and-poly arrays under "Array"; the big/small tiers have their own
# class names. nil if t isn't an array variant.
-> source_class_for_array_type(t)
  if is_typed_array_type?(t)
    return "Array"
  if is_big_array_type?(t)
    return "BigArray"
  if is_small_array_type?(t)
    return "SmallArray"
  nil

# Translate a small_array_* / big_array_* type symbol to
# the equivalent typed_array_* symbol, so the typed-array element-bits
# and signed? helpers can be reused. nil for non-array types.
-> small_array_to_typed_array_type(t)
  if t == nil
    return nil
  s = t.to_s()
  suffix = nil
  if s.starts_with?("small_array_")
    suffix = s.slice(12, s.size() - 12)
  elsif s == "small_array"
    suffix = "w64"
  elsif s.starts_with?("big_array_")
    suffix = s.slice(10, s.size() - 10)
  elsif s == "big_array"
    suffix = "w64"
  if suffix == nil
    return nil
  case suffix
  when "bool", "u1" then :typed_array_bool
  when "u4"   then :typed_array_u4
  when "i4"   then :typed_array_i4
  when "u8"   then :typed_array_u8
  when "i8"   then :typed_array_i8
  when "u16"  then :typed_array_u16
  when "i16"  then :typed_array_i16
  when "u32"  then :typed_array_u32
  when "i32"  then :typed_array_i32
  when "u64"  then :typed_array_u64
  when "i64"  then :typed_array_i64
  when "f32"  then :typed_array_f32
  when "f64"  then :typed_array_f64
  when "f16"  then :typed_array_f16
  when "bf16" then :typed_array_bf16
  when "f8_e4m3" then :typed_array_f8_e4m3
  when "f8_e5m2" then :typed_array_f8_e5m2
  when "w64"  then :typed_array_w64
  else nil

-> typed_array_element_value_type(t)
  if t == :bool_array
    return :bool
  elem_t = t
  if is_big_array_type?(t) || is_small_array_type?(t)
    elem_t = small_array_to_typed_array_type(t)
  if elem_t == :typed_array_bool
    return :bool
  if elem_t == :typed_array_u4
    return :u4
  if elem_t == :typed_array_i4
    return :i4
  if elem_t == :typed_array_i8
    return :i8
  if elem_t == :typed_array_u8
    return :u8
  if elem_t == :typed_array_i16
    return :i16
  if elem_t == :typed_array_u16
    return :u16
  if elem_t == :typed_array_i32
    return :i32
  if elem_t == :typed_array_u32
    return :u32
  if elem_t == :typed_array_i64
    return :i64
  if elem_t == :typed_array_u64
    return :u64
  if elem_t == :typed_array_f32
    return :f32
  if elem_t == :typed_array_f64
    return :f64
  if elem_t == :typed_array_bf16
    return :bf16
  if elem_t == :typed_array_f16
    return :f16
  if elem_t == :typed_array_f8_e4m3
    return :f8_e4m3
  if elem_t == :typed_array_f8_e5m2
    return :f8_e5m2
  if elem_t == :typed_array_f4_e2m1
    return :f4_e2m1
  nil

-> iterator_block_param_types(recv_type, method_name)
  if method_name == "each_line"
    return [:string]
  if method_name == "each_byte"
    return [:i64]
  elem_t = typed_array_element_value_type(recv_type)
  if elem_t == nil
    return nil
  if method_name in ("each" "map" "select" "reject" "find" "detect" "all?" "any?" "none?" "count" "flat_map" "group_by" "partition" "find_index")
    return [elem_t]
  if method_name in ("each_with_index" "map_with_index")
    return [elem_t, :i64]
  if method_name == "reduce"
    return [nil, elem_t]
  nil

# -- Iterator method lookup tables --

-> inline_array_iterator_method?(method_name)
  method_name in ("each" "find" "detect" "all?" "any?" "none?")

-> inline_closure_arg_iterator_method?(method_name)
  method_name in ("each" "map" "select" "reject" "find" "detect" "all?" "any?" "none?" "count" "reduce" "flat_map" "each_with_index" "map_with_index" "group_by" "partition" "find_index" "each_slice" "each_cons")

# -- Exact-tag overload gates (B3) --
#
# Typed-overload dispatch gates (`__compiler_overload_is_a`) normally lower
# to a `w_value_is_a` ancestry call. For a type name whose membership test
# is EQUIVALENT to a NaN-box tag test — for every possible value, not just
# values of the type — the gate can instead be an inline tag compare, which
# the optimizer sees through (`w_value_is_a` is declared `nounwind`-only,
# so the call is an optimization barrier) and which later passes use to
# prove operand tags inside the selected overload body.
#
# Equivalence, not tag-injectivity, is the admission rule: inline `Int`
# values map to 0xFFFA, but both `Int` and its generic `Integer` parent also
# accept BigInt, so an exact compare would silently drop heap integers. A name
# is admitted only when `w_value_is_a(v, name)` agrees with
# the tag test for ALL v — which excludes every name appearing in more
# than one arm of `w_primitive_is_a_type_name` (runtime.c) and every
# ancestor in the numeric/string/array towers, leaving essentially BigInt.
#
# THE TABLE BETWEEN THE MARKERS IS GENERATED — do not hand-edit it. It is
# derived from the runtime relation by scripts/gen_tag_table.rb, which
# probes `is_a?` across representative values of every runtime shape and
# admits a name only when one of the three tag-test shapes reproduces the
# relation exactly:
#   :top_tag    — (bits & 0xFFFF000000000000) == tag          (and + icmp)
#   :low_nibble — hi16 == 0, payload >= 0x10, low nibble == subtag
#   :gen_type   — :low_nibble(SUBTAG_GENERIC) + dependent type-byte load
# Run `ruby scripts/gen_tag_table.rb --check` to verify freshness.
#
# The interpreter carries a HAND-COPIED mirror of the same rule
# (interpreter.w, overload_matches_args?): no shared module exists between
# lowering and the interpreter, so the copy is deliberate and guarded by
# an engine-parity spec (spec/compiler/overload_exact_tag_parity_spec.w).

# --- BEGIN GENERATED TAG TABLE (scripts/gen_tag_table.rb) ---
-> overload_exact_tag_entry(name)
  # tag/mask are the signed-i64 spellings of the uint64 bit patterns
  # (a top-level tag and 0xFFFF000000000000).
  if name == "BigInt"
    return {shape: :top_tag, tag: "-1407374883553280", mask: "-281474976710656"}
  nil
# --- END GENERATED TAG TABLE ---

# Scope rule: even an admitted name must fall back to the ancestry call
# when the program registers a class that DESCENDS from it — a subclass
# instance satisfies `is_a?` by ancestry but never carries the primitive
# tag, and ancestry is what routes it to the arm the program wrote for it.
# `known_classes` is fully populated by the registration walk before any
# dispatcher synthesis or call lowering, so the answer is stable for the
# whole compile. Generic templates never enter known_classes, but their
# monomorphized specializations do, so specialized subclasses are seen.
-> class_descends_from?(mod, child, anc)
  cur = child
  guard = 0
  while guard < 64
    cls = mod[:known_classes][cur]
    if cls == nil
      return false
    # Builtin runtime classes (Socket, StandardError, …) enter known_classes
    # as plain placeholder hashes with superclass: nil — no AST accessors.
    if !is_ast_node?(cls)
      return false
    sup = cls.superclass
    if sup == nil
      return false
    sup = "" + sup.to_s()
    if sup == anc
      return true
    cur = sup
    guard += 1
  false

-> exact_tag_name_subclassed?(mod, name)
  cache = mod[:exact_tag_subclassed]
  if cache == nil
    cache = {}
    mod[:exact_tag_subclassed] = cache
  hit = cache[name]
  if hit != nil
    return hit
  found = false
  ks = mod[:known_classes].keys()
  i = 0
  while i < ks.size()
    if found == false && class_descends_from?(mod, "" + ks[i].to_s(), name)
      found = true
    i += 1
  cache[name] = found
  found

# The one lookup call sites use: nil (keep the `w_value_is_a` ancestry
# call) or a test descriptor {shape:, tag:, mask:} for an inline compare.
-> overload_exact_tag_test(mod, name)
  entry = overload_exact_tag_entry(name)
  if entry == nil
    return nil
  if exact_tag_name_subclassed?(mod, name)
    return nil
  entry

-> module_has_custom_is_a?(mod)
  cached = mod[:has_custom_is_a]
  if cached != nil
    return cached
  found = false
  ks = mod[:known_classes].keys()
  ki = 0
  while ki < ks.size() && !found
    cname = "" + ks[ki].to_s()
    cls = mod[:known_classes][cname]
    if cname != "Object" && is_ast_node?(cls) && cls.body != nil
      bi = 0
      while bi < cls.body.size()
        stmt = cls.body[bi]
        if is_ast_node?(stmt) && ast_kind(stmt) == :def && stmt.name == "is_a?" && stmt.body != nil && stmt.body.size() > 0
          found = true
          break
        bi += 1
    ki += 1
  mod[:has_custom_is_a] = found
  found

-> primitive_is_a_subclassed?(mod, name)
  cache = mod[:primitive_is_a_subclassed]
  if cache == nil
    cache = {}
    mod[:primitive_is_a_subclassed] = cache
  hit = cache[name]
  if hit != nil
    return hit
  found = false
  ks = mod[:known_classes].keys()
  i = 0
  while i < ks.size()
    cn = "" + ks[i].to_s()
    ignored_builtin = false
    if name == "Boolean" && cn in ("True" "False")
      ignored_builtin = true
    elsif name in ("Int" "Integer") && cn in ("Int" "BigInt" "Signed" "Unsigned")
      ignored_builtin = true
    elsif name == "Float" && cn in ("Float16" "Float32" "Float64" "Float80" "Float128" "Float256" "BF16" "Normal4")
      ignored_builtin = true
    if !ignored_builtin && class_descends_from?(mod, cn, name)
      found = true
      break
    i += 1
  cache[name] = found
  found

# -- Tag facts --
#
# A PARALLEL side map (`ctx[:tag_facts]`) of NaN-box tag knowledge,
# deliberately outside the type symbols: symbols feed
# overload_signature_key / mangle_type_signature, so refining them would
# change emitted symbol names. A fact is
#   {entry: <overload_exact_tag_entry descriptor>, provenance: p}
# where p is :structural or :inferred.
#   :structural — guaranteed by something that already EXECUTED before
#   this body: the synthesized dispatcher's exact-tag gate, receiver-
#   routed method dispatch, or the weak seam's shape gate. May justify
#   deleting a guard.
#   :inferred — a dataflow-derived claim (`## Type` hints and the like).
#   May only pick a cheaper guard form, NEVER elide one; this class of
#   knowledge has been wrong at runtime before (ops.w's raw-unbox
#   exclusions, lowering.w's nil-typed literal notes).
# An absent fact is nil, absent provenance reads as :inferred, and every
# consumer must converge on "keep the guard" for both.
-> infer_tag(node, ctx)
  if node == nil || !is_ast_node?(node)
    return nil
  facts = ctx[:tag_facts]
  if facts == nil
    return nil
  k = ast_kind(node)
  if k == :var
    return facts[node.name]
  if k == :self_ref
    return facts["__self"]
  nil

-> tag_fact_structural?(fact)
  fact != nil && fact[:provenance] == :structural

# True when a trailing block on `recv.name` should iterate the call's RESULT
# (implicit `.each`) rather than be passed to `name` as a block — i.e. `name`
# takes no block of its own. Block-taking methods are excluded three ways:
# declared-in-`.w` (mod[:block_method_names], gathers `&`/yield from every
# def), the inline iterator list, and the runtime iteration builtins that have
# no `.w` signature (times/upto/sort_by/…). Operators and `new` never qualify.
-> method_takes_no_block?(mod, mname)
  if mname == nil
    return false
  # Only plain lowercase-identifier method names are candidates; operators
  # (`+`, `<<`, `[]`, `-@`, …) and constructors never take an implicit-each block.
  c0 = mname[0]
  if !((c0 >= "a" && c0 <= "z") || c0 == "_")
    return false
  if mname == "new"
    return false
  if mod[:block_method_names][mname] == true
    return false
  if inline_closure_arg_iterator_method?(mname)
    return false
  if mname in ("each" "map" "select" "reject" "filter" "filter_map" "find" "find_index" "detect" "all?" "any?" "none?" "count" "reduce" "inject" "flat_map" "each_with_index" "map_with_index" "group_by" "partition" "each_slice" "each_cons" "each_with_object" "chunk_while" "take_while" "drop_while" "sort" "sort_by" "min_by" "max_by" "sum" "zip" "times" "upto" "downto" "step" "cycle" "tap" "then" "loop")
    return false
  true

-> infer_view_field_type(ft)
  if ft == nil
    return nil
  if ft.starts_with?("*")
    return :i64
  case ft
    "u8"   => :u8
    "u16"  => :u16
    "u32"  => :u32
    "u64"  => :u64
    "i8"   => :i8
    "i16"  => :i16
    "i32"  => :i32
    "i64"  => :i64
    "bool" => :bool
    "f32"  => :f32
    "f64"  => :f64
    => nil

-> infer_view_inline_elem_type(ft)
  if ft == nil || ft.starts_with?("*")
    return nil
  bracket = ft.index("\[")
  if bracket == nil || !ft.ends_with?("\]")
    return nil
  infer_view_field_type(ft.slice(0, bracket))
