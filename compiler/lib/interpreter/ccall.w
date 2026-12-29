+ Interpreter

  # Source-level `ccall(...)` — the only way interpreted code reaches a
  # runtime call that can block (Channel#send/receive, sleeps, locks), and
  # hence the only place the cooperative scheduler can run another goroutine
  # in the middle of this one's evaluation. Once goroutines exist, reinstall
  # the caller's interpreter context after the call: whatever ran meanwhile
  # left its own dispatch stacks and signal record in the ivars (see
  # spawn_goroutine). Before the first `go` this is a plain forward.
  -> dispatch_interpreted_ccall(args)
    if @sandboxed && args.size() > 0
      sandbox_check_ccall("" + args[0])
    if !@goroutines_active
      return dispatch_interpreted_ccall_inner(args)
    saved = goroutine_context()
    result = nil
    begin
      result = dispatch_interpreted_ccall_inner(args)
    ensure
      restore_goroutine_context(saved)
    result

  -> dispatch_interpreted_ccall_inner(args)
    if args.size() == 0
      raise "ccall requires a runtime function name"
    cname = "" + args[0]
    case cname
    # The OS compatibility facade uses the runtime spellings to avoid
    # implicit self dispatch. Keep the builtin arity and sandbox gates.
    when "__w_capture", "__w_system", "__w_read_file", "__w_read_file_bytes", "__w_file_size", "__w_file_mtime_ns", "__w_write_file"
      name = cname.slice(4, cname.size() - 4)
      operands = args.copy(1, args.size() - 1)
      count = name == "write_file" ? 2 : 1
      builtin_expect_argc(self, name, operands, nil, count, count)
      return dispatch_builtin(self, name, nil, operands, nil)
    when "w_value_free_w"
      if args.size() != 2
        raise "w_value_free_w expects one value"
      # Interpreted values remain owned by their environments and containers.
      # Explicit native disposal is a lifetime hint here; freeing the backing
      # object would leave those interpreter references dangling.
      return 0
    when "w_atomic_new"
      if args.size() != 2
        raise "w_atomic_new expects one argument"
      return ccall("w_atomic_new", args[1])
    when "w_atomic_increment"
      if args.size() != 2
        raise "w_atomic_increment expects one receiver"
      return ccall("w_atomic_increment", args[1])
    when "w_atomic_decrement"
      if args.size() != 2
        raise "w_atomic_decrement expects one receiver"
      return ccall("w_atomic_decrement", args[1])
    when "w_atomic_get"
      if args.size() != 2
        raise "w_atomic_get expects one receiver"
      return ccall("w_atomic_get", args[1])
    when "w_atomic_set"
      if args.size() != 3
        raise "w_atomic_set expects one receiver and one value"
      return ccall("w_atomic_set", args[1], args[2])
    when "w_atomic_exchange"
      if args.size() != 3
        raise "w_atomic_exchange expects one receiver and one value"
      return ccall("w_atomic_exchange", args[1], args[2])
    when "w_atomic_add"
      if args.size() != 3
        raise "w_atomic_add expects one receiver and one delta"
      return ccall("w_atomic_add", args[1], args[2])
    when "w_atomic_fetch_sub"
      if args.size() != 3
        raise "w_atomic_fetch_sub expects one receiver and one delta"
      return ccall("w_atomic_fetch_sub", args[1], args[2])
    when "w_atomic_cas"
      if args.size() != 4
        raise "w_atomic_cas expects one receiver, expected, and desired"
      return ccall("w_atomic_cas", args[1], args[2], args[3])
    when "__w_proc_spawn"
      if args.size() != 2 || type(args[1]) != "Array"
        raise "__w_proc_spawn expects an argv array"
      return ccall("__w_proc_spawn", args[1])
    when "__w_proc_wait"
      if args.size() != 3
        raise "__w_proc_wait expects a pid and blocking flag"
      return ccall("__w_proc_wait", args[1], args[2])
    when "w_setenv"
      if args.size() != 3
        raise "w_setenv expects a name and value"
      return ccall("w_setenv", args[1], args[2])
    when "w_unsetenv"
      if args.size() != 2
        raise "w_unsetenv expects a name"
      return ccall("w_unsetenv", args[1])
    when "w_env_keys"
      if args.size() != 1
        raise "w_env_keys expects no arguments"
      return ccall("w_env_keys")
    when "w_env_to_h"
      if args.size() != 1
        raise "w_env_to_h expects no arguments"
      return ccall("w_env_to_h")
    when "__w_file_join"
      if args.size() != 3
        raise "__w_file_join expects two path components"
      return ccall("__w_file_join", args[1], args[2])
    when "__w_file_read_dir"
      if args.size() != 2
        raise "__w_file_read_dir expects one path"
      return ccall("__w_file_read_dir", args[1])
    when "__w_read_file_prefix"
      if args.size() != 3
        raise "__w_read_file_prefix expects a path and byte limit"
      return ccall("__w_read_file_prefix", args[1], args[2])
    # FileHandle (core/file.w) stdio primitives.
    when "__w_file_handle_open"
      if args.size() != 3
        raise "__w_file_handle_open expects a path and mode"
      return ccall("__w_file_handle_open", args[1], args[2])
    when "__w_file_handle_write"
      if args.size() != 3
        raise "__w_file_handle_write expects a handle and data"
      return ccall("__w_file_handle_write", args[1], args[2])
    when "__w_file_handle_read"
      if args.size() != 3
        raise "__w_file_handle_read expects a handle and length"
      return ccall("__w_file_handle_read", args[1], args[2])
    when "__w_file_handle_gets"
      if args.size() != 3
        raise "__w_file_handle_gets expects a handle and chomp flag"
      return ccall("__w_file_handle_gets", args[1], args[2])
    when "__w_file_handle_flush"
      if args.size() != 2
        raise "__w_file_handle_flush expects a handle"
      return ccall("__w_file_handle_flush", args[1])
    when "__w_file_handle_close"
      if args.size() != 2
        raise "__w_file_handle_close expects a handle"
      return ccall("__w_file_handle_close", args[1])
    when "__w_file_handle_seek"
      if args.size() != 4
        raise "__w_file_handle_seek expects a handle, offset and whence"
      return ccall("__w_file_handle_seek", args[1], args[2], args[3])
    when "__w_file_handle_tell"
      if args.size() != 2
        raise "__w_file_handle_tell expects a handle"
      return ccall("__w_file_handle_tell", args[1])
    when "__w_file_handle_eof"
      if args.size() != 2
        raise "__w_file_handle_eof expects a handle"
      return ccall("__w_file_handle_eof", args[1])
    when "w_chan_new"
      if args.size() != 2
        raise "w_chan_new expects one capacity"
      return ccall("w_chan_new", args[1])
    when "w_mutex_new"
      if args.size() != 1
        raise "w_mutex_new expects no arguments"
      return ccall("w_mutex_new")
    when "w_mutex_lock"
      if args.size() != 2
        raise "w_mutex_lock expects one receiver"
      return ccall("w_mutex_lock", args[1])
    when "w_mutex_try_lock"
      if args.size() != 2
        raise "w_mutex_try_lock expects one receiver"
      return ccall("w_mutex_try_lock", args[1])
    when "w_mutex_unlock"
      if args.size() != 2
        raise "w_mutex_unlock expects one receiver"
      return ccall("w_mutex_unlock", args[1])
    when "w_mutex_locked"
      if args.size() != 2
        raise "w_mutex_locked expects one receiver"
      return ccall("w_mutex_locked", args[1])
    when "w_chan_new_unbounded"
      if args.size() != 1
        raise "w_chan_new_unbounded expects no arguments"
      return ccall("w_chan_new_unbounded")
    when "w_chan_recv"
      if args.size() != 2
        raise "w_chan_recv expects one receiver"
      return ccall("w_chan_recv", args[1])
    when "w_chan_recv_result"
      if args.size() != 2
        raise "w_chan_recv_result expects one receiver"
      return ccall("w_chan_recv_result", args[1])
    when "w_chan_try_recv_result"
      if args.size() != 2
        raise "w_chan_try_recv_result expects one receiver"
      return ccall("w_chan_try_recv_result", args[1])
    when "w_chan_recv_timeout_result"
      if args.size() != 3
        raise "w_chan_recv_timeout_result expects one receiver and timeout"
      return ccall("w_chan_recv_timeout_result", args[1], args[2])
    when "w_chan_send"
      if args.size() != 3
        raise "w_chan_send expects one receiver and value"
      return ccall("w_chan_send", args[1], args[2])
    when "w_chan_try_send"
      if args.size() != 3
        raise "w_chan_try_send expects one receiver and value"
      return ccall("w_chan_try_send", args[1], args[2])
    when "w_chan_try_send_result"
      if args.size() != 3
        raise "w_chan_try_send_result expects one receiver and value"
      return ccall("w_chan_try_send_result", args[1], args[2])
    when "w_chan_send_timeout"
      if args.size() != 4
        raise "w_chan_send_timeout expects one receiver, value, and timeout"
      return ccall("w_chan_send_timeout", args[1], args[2], args[3])
    when "w_sync_handle_kind_support"
      if args.size() != 2
        raise "w_sync_handle_kind_support expects one value"
      return ccall("w_sync_handle_kind_support", args[1])
    when "w_chan_close"
      if args.size() != 2
        raise "w_chan_close expects one receiver"
      return ccall("w_chan_close", args[1])
    when "__w_sleep"
      if args.size() != 2
        raise "__w_sleep expects one duration"
      return ccall("__w_sleep", args[1])
    when "w_thread_join"
      if args.size() != 2
        raise "w_thread_join expects one receiver"
      if interpreted_thread?(args[1])
        return args[1][:ivars]["@__thread_result"]
      return ccall("w_thread_join", args[1])
    when "w_thread_join_timeout"
      if args.size() != 3
        raise "w_thread_join_timeout expects one receiver and timeout"
      if interpreted_thread?(args[1])
        return true
      ms_raw = ccall_nobox("w_numeric_to_i64", args[2]) ## i64
      return ccall_rawargs("w_thread_join_timeout", args[1], ms_raw)
    when "w_thread_alive"
      if args.size() != 2
        raise "w_thread_alive expects one receiver"
      if interpreted_thread?(args[1])
        return args[1][:ivars]["@__thread_alive"]
      return ccall("w_thread_alive", args[1])
    when "w_thread_kill"
      if args.size() != 2
        raise "w_thread_kill expects one receiver"
      if interpreted_thread?(args[1])
        args[1][:ivars]["@__thread_alive"] = false
        args[1][:ivars]["@__thread_killed"] = true
        return nil
      return ccall("w_thread_kill", args[1])
    when "__w_file_mmap"
      if args.size() != 2
        raise "__w_file_mmap expects one argument"
      return ccall("__w_file_mmap", args[1])
    when "__w_mmap_as_typed"
      if args.size() != 3
        raise "__w_mmap_as_typed expects two arguments"
      # The public source leaves pass fixed raw-i64 encodings. Interpreter
      # values are boxed, so make that one mixed-ABI conversion explicit here.
      ebits = ccall_nobox("w_numeric_to_i64", args[2]) ## i64
      return ccall_rawargs("__w_mmap_as_typed", args[1], ebits)
    # The tree walker executes on one host thread, so ordinary typed-array
    # accesses are the exact semantic mirror of these compiled C11 atomics.
    # Keep the narrow allowlist explicit: source cannot turn an arbitrary
    # ccall string into native memory access, while libraries using atomic
    # publication remain interpreter-compatible.
    when "__w_arr_load_acq"
      if args.size() != 3
        raise "__w_arr_load_acq expects an array and index"
      return ccall("w_array_get", args[1], args[2])
    when "__w_arr_store_rel"
      if args.size() != 4
        raise "__w_arr_store_rel expects an array, index, and value"
      z = ccall("w_array_set", args[1], args[2], args[3])
      return nil
    when "__w_arr_fetch_add"
      if args.size() != 4
        raise "__w_arr_fetch_add expects an array, index, and delta"
      old = ccall("w_array_get", args[1], args[2])
      z = ccall("w_array_set", args[1], args[2], old + args[3])
      return old
    when "__w_arr_compare_exchange"
      if args.size() != 5
        raise "__w_arr_compare_exchange expects an array, index, expected, and desired"
      if ccall("w_array_get", args[1], args[2]) == args[3]
        z = ccall("w_array_set", args[1], args[2], args[4])
        return 1
      return 0
    when "__w_arr_try_inc_below"
      if args.size() != 4
        raise "__w_arr_try_inc_below expects an array, index, and limit"
      current = ccall("w_array_get", args[1], args[2])
      if current < args[3]
        current += 1
        z = ccall("w_array_set", args[1], args[2], current)
        return current
      return 0
    when "__w_u32_merge_count"
      if args.size() != 6
        raise "__w_u32_merge_count expects two arrays, two offsets, and a word count"
      return ccall("__w_u32_merge_count", args[1], args[2], args[3], args[4], args[5])
    when "__w_u32_andnot_count"
      if args.size() != 6
        raise "__w_u32_andnot_count expects two arrays, two offsets, and a word count"
      return ccall("__w_u32_andnot_count", args[1], args[2], args[3], args[4], args[5])
    when "__w_u32_fill_flops"
      if args.size() != 2
        raise "__w_u32_fill_flops expects one counts array"
      return ccall("__w_u32_fill_flops", args[1])
    when "__w_u32_flops"
      if args.size() != 2
        raise "__w_u32_flops expects one counts array"
      return ccall("__w_u32_flops", args[1])
    when "w_int"
      # A compiled source method uses w_int only to turn a raw signed i64 into
      # its canonical immediate/BigInt WValue. Integers are already arbitrary
      # precision values in the tree walker, so the exact mirror is identity.
      if args.size() != 2 || !(type(args[1]) in ("Int" "BigInt"))
        raise "w_int expects one Integer argument"
      return args[1]
    when "w_u64", "w_u128"
      # The machine ascription already wrapped the unsigned value to its
      # declared width. Boxing preserves the entire Integer in the tree walker.
      if args.size() != 2 || !(type(args[1]) in ("Int" "BigInt"))
        raise "[cname] expects one Integer argument"
      return args[1]
    when "w_freeze"
      if args.size() != 2
        raise "w_freeze expects one argument"
      return ccall("w_freeze", args[1])
    when "w_frozen_p"
      if args.size() != 2
        raise "w_frozen_p expects one argument"
      return ccall("w_frozen_p", args[1])
    when "w_num_to_float"
      if args.size() != 2
        raise "w_num_to_float expects one numeric argument"
      return ccall("w_num_to_float", args[1])
    when "w_chr_range_error"
      if args.size() != 2
        raise "w_chr_range_error expects one argument"
      return ccall("w_chr_range_error", args[1])
    when "w_float_to_int"
      if args.size() != 2
        raise "w_float_to_int expects one argument"
      return ccall("w_float_to_int", args[1])
    when "w_decimal_to_int"
      if args.size() != 3
        raise "w_decimal_to_int expects two arguments"
      return ccall("w_decimal_to_int", args[1], args[2])
    when "w_decimal_round"
      if args.size() != 3
        raise "w_decimal_round expects two arguments"
      return ccall("w_decimal_round", args[1], args[2])
    when "w_small_array_new"
      # Narrow fixture/constructor bridge for exercising runtime-backed
      # SmallArray source methods under eval mode. Convert the public WValue
      # arguments back to the raw C ABI explicitly.
      if args.size() != 4
        raise "w_small_array_new expects ebits, size, and bytes pointer"
      ebits = ccall_nobox("w_numeric_to_i64", args[1]) ## i64
      size = ccall_nobox("w_numeric_to_i64", args[2]) ## i64
      bytes = ccall_nobox("w_numeric_to_i64", args[3]) ## i64
      return ccall_rawargs("w_small_array_new", ebits, size, bytes)
    when "w_big_array_view"
      # BigArray views are the public route that can carry the full signed-i64
      # size header patterns needed to verify w_int overflow parity.
      if args.size() != 4
        raise "w_big_array_view expects data pointer, ebits, and length"
      data = ccall_nobox("w_numeric_to_i64", args[1]) ## i64
      ebits = ccall_nobox("w_numeric_to_i64", args[2]) ## i64
      length = ccall_nobox("w_numeric_to_i64", args[3]) ## i64
      return ccall_rawargs("w_big_array_view", data, ebits, length)
    when "w_quantity_unit_name"
      # Unit symbol of a Quantity, nil for any other value. The safe way to
      # test "is this a quantity?" without method dispatch (whose inline
      # caches cannot distinguish the 0xFFFD quantity/decimal box kinds in
      # compiled code) — core/physics relies on it in both engines.
      if args.size() != 2
        raise "w_quantity_unit_name expects one argument"
      return ccall("w_quantity_unit_name", args[1])
    when "w_quantity_value"
      # Bare numeric value (Decimal) of a Quantity — core/quantity.w#value.
      if args.size() != 2
        raise "w_quantity_value expects one argument"
      return ccall("w_quantity_value", args[1])
    when "w_quantity_to_f"
      # Evaluated Float of a Quantity (π-quantities collapse to coeff·π) —
      # core/quantity.w#to_f.
      if args.size() != 2
        raise "w_quantity_to_f expects one argument"
      return ccall("w_quantity_to_f", args[1])
    when "w_quantity_point"
      if args.size() != 3
        raise "w_quantity_point expects a quantity and origin"
      return ccall("w_quantity_point", args[1], args[2])
    when "w_quantity_delta"
      if args.size() != 3
        raise "w_quantity_delta expects a quantity and origin"
      return ccall("w_quantity_delta", args[1], args[2])
    when "w_quantity_point_p"
      if args.size() != 2
        raise "w_quantity_point_p expects one argument"
      return ccall("w_quantity_point_p", args[1])
    when "w_quantity_delta_p"
      if args.size() != 2
        raise "w_quantity_delta_p expects one argument"
      return ccall("w_quantity_delta_p", args[1])
    when "w_quantity_origin"
      if args.size() != 2
        raise "w_quantity_origin expects one argument"
      return ccall("w_quantity_origin", args[1])
    when "w_quantity_equivalent"
      if args.size() != 4
        raise "w_quantity_equivalent expects a quantity, target unit, and bridge"
      return ccall("w_quantity_equivalent", args[1], args[2], args[3])
    when "w_quantity_pipe"
      # Unit attach/convert used by Array#stdev's quantity arm; also maps
      # elementwise over arrays.
      if args.size() != 4
        raise "w_quantity_pipe expects three arguments"
      return ccall("w_quantity_pipe", args[1], args[2], args[3])
    when "w_executable_path"
      if args.size() != 1
        raise "w_executable_path expects no arguments"
      return ccall("w_executable_path")
    when "w_executable_dir"
      if args.size() != 1
        raise "w_executable_dir expects no arguments"
      return ccall("w_executable_dir")
    when "w_cpu_count"
      if args.size() != 1
        raise "w_cpu_count expects no arguments"
      return ccall("w_cpu_count")
    when "w_memwatch_get_footprint"
      return ccall("w_memwatch_get_footprint")

    when "w_memwatch_get_limit"
      return ccall("w_memwatch_get_limit")

    when "w_memwatch_set_limit"
      if args.size() != 2
        raise "w_memwatch_set_limit expects one argument"
      return ccall("w_memwatch_set_limit", args[1])

    when "w_physical_memory_bytes"
      if args.size() != 1
        raise "w_physical_memory_bytes expects no arguments"
      return ccall("w_physical_memory_bytes")
    when "w_to_s"
      # Source-defined objects exist only in this interpreter environment;
      # native w_to_s cannot see their method table. Route through the tree
      # walker's equivalent only for those objects so core methods retain
      # custom to_s side effects. Native values keep runtime conversion
      # details (`w_to_s(nil) == ""`); `<<` uses to_s, not inspect.
      value = args[1]
      if type(value) == "Hash" && value.has_key?(:rt) && value[:rt] == :object
        # The to_s of an object made by `Float.new` asks for its own text.
        asking = @method_stack.last()
        if asking != nil && asking[:name] == "to_s" && wvalue_bits(current_self()) == wvalue_bits(value)
          return "#<" + value[:w_class][:name] + ">"
        return w_to_s(value)
      return ccall("w_to_s", value)
    when "w_rational_numerator"
      if args.size() != 2
        raise "w_rational_numerator expects one Rational"
      return ccall("w_rational_numerator", args[1])
    when "w_rational_denominator"
      if args.size() != 2
        raise "w_rational_denominator expects one Rational"
      return ccall("w_rational_denominator", args[1])
    when "w_strbuf_append"
      return ccall("w_strbuf_append", args[1], args[2])
    when "w_strbuf_to_s"
      return ccall("w_strbuf_to_s", args[1])
    when "w_slab_freeze_safe"
      if args.size() != 1
        raise "w_slab_freeze_safe expects no arguments"
      # Test/support bridge for representation-sensitive source methods. The
      # helper returns a regular WValue and is safe to expose through the same
      # narrow allowlist as StringBuffer storage calls.
      return ccall("w_slab_freeze_safe")
    when "w_hash_has_key"
      # Storage-only Hash membership bridge used by source algorithms that
      # keep their key-equivalence policy in Tungsten. Arity/type checks keep
      # eval mode from turning the ccall string into a fatal native boundary.
      if args.size() != 3
        raise "w_hash_has_key expects two arguments"
      if type(args[1]) != "Hash"
        raise "w_hash_has_key expects a Hash receiver"
      return ccall("w_hash_has_key", args[1], args[2])
    when "w_hash_set"
      if args.size() != 4
        raise "w_hash_set expects three arguments"
      if type(args[1]) != "Hash"
        raise "w_hash_set expects a Hash receiver"
      return ccall("w_hash_set", args[1], args[2], args[3])
    when "w_string_bytes_view"
      return ccall("w_string_bytes_view", args[1])
    when "w_string_chars"
      if args.size() != 2
        raise "w_string_chars expects one argument"
      return ccall("w_string_chars", args[1])
    when "w_base64_encode_input"
      return ccall("w_base64_encode_input", args[1])
    when "w_base64_decode_input"
      return ccall("w_base64_decode_input", args[1])
    when "w_string_from_byte_array"
      return ccall("w_string_from_byte_array", args[1])
    when "w_string_take_byte_array"
      return ccall("w_string_take_byte_array", args[1], args[2])
    when "w_string_reverse"
      return ccall("w_string_reverse", args[1])
    when "w_string_normalize"
      if args.size() != 3
        raise "w_string_normalize expects a receiver and a form"
      nf = ccall_nobox("w_numeric_to_i64", args[2]) ## i64
      return ccall("w_string_normalize", args[1], nf)
    when "w_class_by_name"
      if args.size() != 2
        raise "w_class_by_name expects one argument"
      # The tree walker's classes are interpreter objects, not runtime
      # WClass registrations — resolve through the interpreter's own
      # registry (autoloading like any constant reference) so `.new` on
      # the result dispatches.
      cn = args[1].to_s
      try_autoload_class(cn)
      ik = @classes[cn]
      if ik != nil
        return ik
      return nil
    when "w_string_from_codes"
      if args.size() != 4
        raise "w_string_from_codes expects codes, start, and length"
      return ccall("w_string_from_codes", args[1], args[2], args[3])
    when "w_string_count"
      if pattern_value?(args[2])
        return dispatch_method(args[2], "count", [args[1]], nil, nil)
      return ccall("w_string_count", args[1], text_argument(args[2]))
    when "w_text_argument"
      return text_argument(args[1])
    when "w_int_to_str_boxed"
      return ccall("w_int_to_str_boxed", args[1])
    when "w_int_to_str_base_boxed"
      return ccall("w_int_to_str_base_boxed", args[1], args[2])
    when "bigint_powmod_any"
      return ccall("bigint_powmod_any", args[1], args[2], args[3])
    when "w_bigint_gcd"
      return ccall("w_bigint_gcd", args[1], args[2])
    when "w_bigint_lcm"
      return ccall("w_bigint_lcm", args[1], args[2])
    when "w_bigint_prime_q"
      return ccall("w_bigint_prime_q", args[1])
    when "w_bigint_add"
      return ccall("w_bigint_add", args[1], args[2])
    when "w_bigint_sub"
      return ccall("w_bigint_sub", args[1], args[2])
    when "w_bigint_mul_builtin_exact"
      return ccall("w_bigint_mul_builtin_exact", args[1], args[2])
    when "w_bit_and"
      return ccall("w_bit_and", args[1], args[2])
    when "w_bit_or"
      return ccall("w_bit_or", args[1], args[2])
    when "w_bit_xor"
      return ccall("w_bit_xor", args[1], args[2])
    when "w_bigint_div"
      return ccall("w_bigint_div", args[1], args[2])
    when "w_bigint_mod"
      return ccall("w_bigint_mod", args[1], args[2])
    when "w_bigint_shl"
      return ccall("w_bigint_shl", args[1], args[2])
    when "w_bigint_shr"
      return ccall("w_bigint_shr", args[1], args[2])
    when "w_bit_shl"
      return ccall("w_bit_shl", args[1], args[2])
    when "w_bit_shr"
      return ccall("w_bit_shr", args[1], args[2])
    when "w_bigint_to_f"
      return ccall("w_bigint_to_f", args[1])
    when "w_bigint_to_s"
      return ccall("w_bigint_to_s", args[1], args[2])
    when "bigint_isqrt_any"
      return ccall("bigint_isqrt_any", args[1])
    when "w_bigint_mark_shared_value"
      return ccall("w_bigint_mark_shared_value", args[1])
    when "w_bigint_shared_value"
      return ccall("w_bigint_shared_value", args[1])
    when "w_bigint_divmod"
      return ccall("w_bigint_divmod", args[1], args[2])
    when "w_bigint_tdiv"
      return ccall("w_bigint_tdiv", args[1], args[2])
    when "w_bigint_tmod"
      return ccall("w_bigint_tmod", args[1], args[2])
    when "w_bigint_tdivmod"
      return ccall("w_bigint_tdivmod", args[1], args[2])
    when "w_bigint_fdiv"
      return ccall("w_bigint_fdiv", args[1], args[2])
    when "w_bigint_fmod"
      return ccall("w_bigint_fmod", args[1], args[2])
    when "w_bigint_fdivmod"
      return ccall("w_bigint_fdivmod", args[1], args[2])
    when "w_bigint_cdiv"
      return ccall("w_bigint_cdiv", args[1], args[2])
    when "w_bigint_cmod"
      return ccall("w_bigint_cmod", args[1], args[2])
    when "w_bigint_cdivmod"
      return ccall("w_bigint_cdivmod", args[1], args[2])
    when "w_bigint_divexact"
      return ccall("w_bigint_divexact", args[1], args[2])
    when "w_bigint_divisible_p"
      return ccall("w_bigint_divisible_p", args[1], args[2])
    when "w_bigint_congruent_p"
      return ccall("w_bigint_congruent_p", args[1], args[2], args[3])
    when "w_bigint_isqrt_rem"
      return ccall("w_bigint_isqrt_rem", args[1])
    when "w_bigint_iroot"
      return ccall("w_bigint_iroot", args[1], args[2])
    when "w_bigint_iroot_rem"
      return ccall("w_bigint_iroot_rem", args[1], args[2])
    when "w_bigint_perfect_square_p"
      return ccall("w_bigint_perfect_square_p", args[1])
    when "w_bigint_perfect_power_p"
      return ccall("w_bigint_perfect_power_p", args[1])
    when "w_bigint_gcdext"
      return ccall("w_bigint_gcdext", args[1], args[2])
    when "w_bigint_invmod"
      return ccall("w_bigint_invmod", args[1], args[2])
    when "w_bigint_jacobi"
      return ccall("w_bigint_jacobi", args[1], args[2])
    when "w_bigint_kronecker"
      return ccall("w_bigint_kronecker", args[1], args[2])
    when "w_bigint_nextprime"
      return ccall("w_bigint_nextprime", args[1])
    when "w_bigint_prevprime"
      return ccall("w_bigint_prevprime", args[1])
    when "w_bigint_remove"
      return ccall("w_bigint_remove", args[1], args[2])
    when "w_bigint_fac_ui"
      return ccall("w_bigint_fac_ui", args[1])
    when "w_bigint_2fac_ui"
      return ccall("w_bigint_2fac_ui", args[1])
    when "w_bigint_mfac_uiui"
      return ccall("w_bigint_mfac_uiui", args[1], args[2])
    when "w_bigint_primorial_ui"
      return ccall("w_bigint_primorial_ui", args[1])
    when "w_bigint_bin_ui"
      return ccall("w_bigint_bin_ui", args[1], args[2])
    when "w_bigint_fib_ui"
      return ccall("w_bigint_fib_ui", args[1])
    when "w_bigint_fib2_ui"
      return ccall("w_bigint_fib2_ui", args[1])
    when "w_bigint_lucnum_ui"
      return ccall("w_bigint_lucnum_ui", args[1])
    when "w_bigint_lucnum2_ui"
      return ccall("w_bigint_lucnum2_ui", args[1])
    when "w_bigint_bit_length"
      return ccall("w_bigint_bit_length", args[1])
    when "w_bigint_sizeinbase"
      return ccall("w_bigint_sizeinbase", args[1], args[2])
    when "w_bigint_popcount"
      return ccall("w_bigint_popcount", args[1])
    when "w_bigint_hamdist"
      return ccall("w_bigint_hamdist", args[1], args[2])
    when "w_bigint_scan1"
      return ccall("w_bigint_scan1", args[1], args[2])
    when "w_bigint_scan0"
      return ccall("w_bigint_scan0", args[1], args[2])
    when "w_bigint_trailing_zeros"
      return ccall("w_bigint_trailing_zeros", args[1])
    when "w_bigint_tstbit"
      return ccall("w_bigint_tstbit", args[1], args[2])
    when "w_bigint_bit_set_p"
      return ccall("w_bigint_bit_set_p", args[1], args[2])
    when "w_bigint_setbit"
      return ccall("w_bigint_setbit", args[1], args[2])
    when "w_bigint_clrbit"
      return ccall("w_bigint_clrbit", args[1], args[2])
    when "w_bigint_combit"
      return ccall("w_bigint_combit", args[1], args[2])
    when "w_bigint_cmpabs"
      return ccall("w_bigint_cmpabs", args[1], args[2])
    when "w_bigint_to_bytes"
      return ccall("w_bigint_to_bytes", args[1], args[2])
    when "w_bigint_from_bytes"
      return ccall("w_bigint_from_bytes", args[1], args[2])
    when "w_str_to_sym"
      return ccall("w_str_to_sym", args[1])
    when "w_algebra_rewrite_source"
      if args.size() != 2
        raise "w_algebra_rewrite_source expects one argument"
      return ccall("w_algebra_rewrite_source", args[1])

    when "w_date_parse"
      if args.size() != 2
        raise "w_date_parse expects one string"
      return ccall("w_date_parse", args[1])
    when "w_date_new_w"
      if args.size() != 8
        raise "w_date_new_w expects seven fields"
      return ccall("w_date_new_w", args[1], args[2], args[3], args[4],
                   args[5], args[6], args[7])
    when "w_date_today"
      if args.size() != 1
        raise "w_date_today expects no arguments"
      return ccall("w_date_today")
    when "w_instant_now"
      if args.size() != 1
        raise "w_instant_now expects no arguments"
      return ccall("w_instant_now")
    when "w_char_new"
      return ccall("w_char_new", args[1])
    when "w_ipv4_parse"
      return ccall("w_ipv4_parse", args[1])
    when "w_ipv4_from_octets"
      return ccall("w_ipv4_from_octets", args[1], args[2], args[3], args[4], args[5])
    when "w_ipv4_in_cidr"
      return ccall("w_ipv4_in_cidr", args[1], args[2])
    when "w_ipv6_parse"
      return ccall("w_ipv6_parse", args[1])
    when "w_ipv6_storage_clone"
      return ccall("w_ipv6_storage_clone", args[1], args[2])
    when "w_ipv6_storage_from_words"
      return ccall("w_ipv6_storage_from_words", args[1], args[2], args[3], args[4], args[5])
    when "w_netaddr_ipv6_p"
      return ccall("w_netaddr_ipv6_p", args[1])
    when "w_ipv6_in_cidr"
      return ccall("w_ipv6_in_cidr", args[1], args[2])
    when "w_ip_in_cidr"
      return ccall("w_ip_in_cidr", args[1], args[2])

    # Dns (core/dns.w): blocks the calling thread until the system resolver answers.
    when "w_dns_lookup"
      if args.size() != 3
        raise "w_dns_lookup expects a host and a timeout"
      return ccall("w_dns_lookup", args[1], args[2])
    when "w_dns_available"
      return ccall("w_dns_available")
    when "w_socket_connect_timeout"
      if args.size() != 4
        raise "w_socket_connect_timeout expects a host, port and timeout"
      return ccall("w_socket_connect_timeout", args[1], args[2], args[3])
    when "w_zstd_decompress"
      if args.size() != 2
        raise "w_zstd_decompress expects data"
      return ccall("w_zstd_decompress", args[1])
    when "w_zstd_compress"
      if args.size() != 3
        raise "w_zstd_compress expects data and a level"
      return ccall("w_zstd_compress", args[1], args[2])

    # UDPSocket (core/udp_socket.w). w_udp_recv/_from park on the event loop
    # like any blocking ccall; dispatch_interpreted_ccall restores this
    # goroutine's context when it resumes.
    when "w_udp_open"
      if args.size() != 2
        raise "w_udp_open expects a family"
      return ccall("w_udp_open", args[1])
    when "w_udp_bind"
      if args.size() != 4
        raise "w_udp_bind expects a handle, host and port"
      return ccall("w_udp_bind", args[1], args[2], args[3])
    when "w_udp_connect"
      if args.size() != 4
        raise "w_udp_connect expects a handle, host and port"
      return ccall("w_udp_connect", args[1], args[2], args[3])
    when "w_udp_send"
      if args.size() != 3
        raise "w_udp_send expects a handle and data"
      return ccall("w_udp_send", args[1], args[2])
    when "w_udp_send_to"
      if args.size() != 5
        raise "w_udp_send_to expects a handle, data, host and port"
      return ccall("w_udp_send_to", args[1], args[2], args[3], args[4])
    when "w_udp_recv"
      if args.size() != 5
        raise "w_udp_recv expects a handle, size, timeout and bytes flag"
      return ccall("w_udp_recv", args[1], args[2], args[3], args[4])
    when "w_udp_recv_from"
      if args.size() != 5
        raise "w_udp_recv_from expects a handle, size, timeout and bytes flag"
      return ccall("w_udp_recv_from", args[1], args[2], args[3], args[4])
    when "w_udp_local_port"
      if args.size() != 2
        raise "w_udp_local_port expects a handle"
      return ccall("w_udp_local_port", args[1])
    when "w_udp_close"
      if args.size() != 2
        raise "w_udp_close expects a handle"
      return ccall("w_udp_close", args[1])

    when "w_mac_parse"
      return ccall("w_mac_parse", args[1])

    when "w_array_shuffle"
      return ccall("w_array_shuffle", args[1])
    when "w_array_uniq"
      return ccall("w_array_uniq", args[1])

    when "w_crypto_random_bytes"
      return ccall("w_crypto_random_bytes", args[1])
    when "w_crypto_md5_bytes"
      return ccall("w_crypto_md5_bytes", args[1])
    when "w_crypto_md5_hex"
      return ccall("w_crypto_md5_hex", args[1])
    when "w_crypto_sha1_bytes"
      return ccall("w_crypto_sha1_bytes", args[1])
    when "w_crypto_sha1_hex"
      return ccall("w_crypto_sha1_hex", args[1])
    when "w_crypto_sha224_bytes"
      return ccall("w_crypto_sha224_bytes", args[1])
    when "w_crypto_sha224_hex"
      return ccall("w_crypto_sha224_hex", args[1])
    when "w_eputs"
      return ccall("w_eputs", args[1])
    when "w_crypto_sha256_bytes"
      return ccall("w_crypto_sha256_bytes", args[1])
    when "w_crypto_sha256_hex"
      return ccall("w_crypto_sha256_hex", args[1])
    when "w_crypto_sha384_bytes"
      return ccall("w_crypto_sha384_bytes", args[1])
    when "w_crypto_sha384_hex"
      return ccall("w_crypto_sha384_hex", args[1])
    when "w_crypto_sha512_bytes"
      return ccall("w_crypto_sha512_bytes", args[1])
    when "w_crypto_sha512_hex"
      return ccall("w_crypto_sha512_hex", args[1])
    when "w_crypto_sha512_224_bytes"
      return ccall("w_crypto_sha512_224_bytes", args[1])
    when "w_crypto_sha512_224_hex"
      return ccall("w_crypto_sha512_224_hex", args[1])
    when "w_crypto_sha512_256_bytes"
      return ccall("w_crypto_sha512_256_bytes", args[1])
    when "w_crypto_sha512_256_hex"
      return ccall("w_crypto_sha512_256_hex", args[1])
    when "w_carr_mul_f64"
      return ccall("w_carr_mul_f64", args[1], args[2])
    when "w_carr_conj_dot_f64"
      return ccall("w_carr_conj_dot_f64", args[1], args[2])
    when "w_carr_scale_f64"
      return ccall("w_carr_scale_f64", args[1], args[2], args[3])
    when "w_crypto_sha3_bytes"
      return ccall("w_crypto_sha3_bytes", args[1], args[2])
    when "w_crypto_sha3_hex"
      return ccall("w_crypto_sha3_hex", args[1], args[2])
    when "w_crypto_shake_bytes"
      return ccall("w_crypto_shake_bytes", args[1], args[2], args[3])
    when "w_crypto_shake_hex"
      return ccall("w_crypto_shake_hex", args[1], args[2], args[3])
    when "w_crypto_crc32"
      return ccall("w_crypto_crc32", args[1])
    when "w_crypto_crc32c"
      return ccall("w_crypto_crc32c", args[1])
    when "w_crypto_aes_gcm_seal"
      return ccall("w_crypto_aes_gcm_seal", args[1], args[2], args[3], args[4])
    when "w_crypto_aes_gcm_open"
      return ccall("w_crypto_aes_gcm_open", args[1], args[2], args[3], args[4])

    when "w_gc_enable"
      return ccall("w_gc_enable")
    when "w_gc_disable"
      return ccall("w_gc_disable")
    when "w_gc_enabled_p"
      return ccall("w_gc_enabled_p")
    when "w_gc_tracking_p"
      return ccall("w_gc_tracking_p")
    when "w_gc_start"
      return ccall("w_gc_start", args[1])
    when "w_gc_minor"
      return ccall("w_gc_minor")
    when "w_gc_major"
      return ccall("w_gc_major")
    when "w_gc_wait_sweep"
      return ccall("w_gc_wait_sweep")
    when "w_gc_keep"
      return ccall("w_gc_keep", args[1])
    when "w_gc_keep_all"
      return ccall("w_gc_keep_all")
    when "w_gc_count"
      return ccall("w_gc_count")
    when "w_gc_stats"
      return ccall("w_gc_stats")
    when "w_gc_young_threshold_get"
      return ccall("w_gc_young_threshold_get")
    when "w_gc_young_threshold_set"
      return ccall("w_gc_young_threshold_set", args[1])
    when "w_gc_old_threshold_get"
      return ccall("w_gc_old_threshold_get")
    when "w_gc_old_threshold_set"
      return ccall("w_gc_old_threshold_set", args[1])

    when "w_uuid_parse"
      return ccall("w_uuid_parse", args[1])
    when "w_uuid_namespace_nil"
      return ccall("w_uuid_namespace_nil")
    when "w_uuid_namespace_dns"
      return ccall("w_uuid_namespace_dns")
    when "w_uuid_namespace_url"
      return ccall("w_uuid_namespace_url")
    when "w_uuid_namespace_oid"
      return ccall("w_uuid_namespace_oid")
    when "w_uuid_namespace_x500"
      return ccall("w_uuid_namespace_x500")
    when "w_uuid_v1"
      return ccall("w_uuid_v1", args[1])
    when "w_uuid_v2"
      return ccall("w_uuid_v2", args[1])
    when "w_uuid_v3"
      return ccall("w_uuid_v3", args[1], args[2])
    when "w_uuid_v4"
      return ccall("w_uuid_v4")
    when "w_uuid_v5"
      return ccall("w_uuid_v5", args[1], args[2])
    when "w_uuid_v6"
      return ccall("w_uuid_v6")
    when "w_uuid_v7"
      return ccall("w_uuid_v7")
    when "w_uuid_v8"
      return ccall("w_uuid_v8", args[1])
    when "w_uuid_byte"
      return ccall("w_uuid_byte", args[1], args[2])
    when "w_uuid_to_s"
      return ccall("w_uuid_to_s", args[1])

    # -- Typed arrays / Tensor / BLAS (core/blas, core/tensor) --
    # Class-side Tensor factories (`Tensor.zeros`) go through f32_array /
    # f64_array → w_array_new_aligned. Only symbols that exist in
    # runtime/runtime.h are listed here.
    when "w_array_new_aligned"
      return ccall("w_array_new_aligned", args[1], args[2])
    when "w_array_new_uninit_sized"
      if args.size() != 3
        raise "w_array_new_uninit_sized expects ebits and length"
      ebits = ccall_nobox("w_numeric_to_i64", args[1]) ## i64
      length = ccall_nobox("w_numeric_to_i64", args[2]) ## i64
      return ccall_rawargs("w_array_zeros", ebits, length)
    when "w_array_memmove_f64"
      return ccall("w_array_memmove_f64", args[1], args[2], args[3])
    when "w_tensor_zeros_f32"
      return ccall("w_tensor_zeros_f32", args[1])
    when "w_tensor_at_f32"
      return ccall("w_tensor_at_f32", args[1], args[2])
    when "w_tensor_set_f32"
      return ccall("w_tensor_set_f32", args[1], args[2], args[3])
    when "w_tensor_shape"
      return ccall("w_tensor_shape", args[1])
    when "w_tensor_rank"
      return ccall("w_tensor_rank", args[1])
    when "w_tensor_view_f32"
      return ccall("w_tensor_view_f32", args[1], args[2], args[3])
    when "w_tensor_slice0_f32"
      return ccall("w_tensor_slice0_f32", args[1], args[2], args[3])
    when "w_blas_sgemm_nn"
      return ccall("w_blas_sgemm_nn", args[1], args[2], args[3], args[4], args[5], args[6])
    when "w_blas_dgemm_nn"
      return ccall("w_blas_dgemm_nn", args[1], args[2], args[3], args[4], args[5], args[6])
    when "w_blas_sgemm_view"
      return ccall("w_blas_sgemm_view", args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10])
    when "w_blas_dgemm_view"
      return ccall("w_blas_dgemm_view", args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10])
    when "w_blas_sgemm_view_scaled"
      return ccall("w_blas_sgemm_view_scaled", args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10], args[11], args[12], args[13])
    when "w_blas_dgemm_view_scaled"
      return ccall("w_blas_dgemm_view_scaled", args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9], args[10], args[11], args[12], args[13])
    when "w_blas_reduce_view"
      return ccall("w_blas_reduce_view", args[1], args[2], args[3], args[4], args[5])
    when "w_blas_reduce_last"
      return ccall("w_blas_reduce_last", args[1], args[2], args[3], args[4], args[5], args[6], args[7])
    when "w_blas_unary_view"
      return ccall("w_blas_unary_view", args[1], args[2], args[3], args[4], args[5], args[6])
    when "w_blas_dot_f64"
      return ccall("w_blas_dot_f64", args[1], args[2], args[3])
    when "w_blas_norm_f64"
      return ccall("w_blas_norm_f64", args[1], args[2])
    when "w_blas_daxpy"
      return ccall("w_blas_daxpy", args[1], args[2], args[3], args[4])
    when "w_blas_dgemv_n"
      return ccall("w_blas_dgemv_n", args[1], args[2], args[3], args[4], args[5])
    when "w_blas_dscal"
      return ccall("w_blas_dscal", args[1], args[2], args[3])
    when "w_blas_dsymv_upper"
      return ccall("w_blas_dsymv_upper", args[1], args[2], args[3], args[4])
    when "w_blas_dsyrk_upper"
      return ccall("w_blas_dsyrk_upper", args[1], args[2], args[3], args[4], args[5], args[6])
    when "w_blas_dtrsm_left_lower"
      return ccall("w_blas_dtrsm_left_lower", args[1], args[2], args[3], args[4], args[5])
    when "w_blas_dgetrf_rowmajor"
      return ccall("w_blas_dgetrf_rowmajor", args[1], args[2], args[3])
    when "w_blas_dgetrs_rowmajor"
      return ccall("w_blas_dgetrs_rowmajor", args[1], args[2], args[3], args[4])
    when "w_blas_dgetrs_many_rowmajor"
      return ccall("w_blas_dgetrs_many_rowmajor", args[1], args[2], args[3], args[4], args[5])
    when "w_blas_dpotrf_lower"
      return ccall("w_blas_dpotrf_lower", args[1], args[2])
    when "w_blas_dpotrs_rowmajor"
      return ccall("w_blas_dpotrs_rowmajor", args[1], args[2], args[3], args[4])
    when "w_blas_dgeqrf_qr"
      return ccall("w_blas_dgeqrf_qr", args[1], args[2], args[3], args[4], args[5])
    when "w_blas_dgeqrf_factor"
      return ccall("w_blas_dgeqrf_factor", args[1], args[2], args[3], args[4])
    when "w_blas_dgeqrf_solve"
      return ccall("w_blas_dgeqrf_solve", args[1], args[2], args[3], args[4], args[5], args[6])
    when "w_blas_dsyev_values"
      return ccall("w_blas_dsyev_values", args[1], args[2], args[3])
    when "w_blas_dgesdd_values"
      return ccall("w_blas_dgesdd_values", args[1], args[2], args[3], args[4])
    when "w_blas_dgesdd_thin"
      return ccall("w_blas_dgesdd_thin", args[1], args[2], args[3], args[4], args[5], args[6])
    when "w_blas_dgelsy"
      return ccall("w_blas_dgelsy", args[1], args[2], args[3], args[4])
    when "w_blas_dgeev"
      # LAPACK eigenvalues bridge (core/linalg.w eigenvalues_lapack).
      return ccall("w_blas_dgeev", args[1], args[2], args[3], args[4])

    # -- Array#csort / #tsort / #skasort / #wolfsort (core/array.w) --
    when "w_array_stable_sort"
      return ccall("w_array_stable_sort", args[1])
    when "w_array_csort"
      return ccall("w_array_csort", args[1])
    when "w_array_csort_range"
      return ccall("w_array_csort_range", args[1], args[2], args[3])
    when "w_array_tsort"
      return ccall("w_array_tsort", args[1])
    when "w_array_skasort"
      return ccall("w_array_skasort", args[1])
    when "w_array_wolfsort"
      return ccall("w_array_wolfsort", args[1])
    when "w_array_ipnsort"
      return ccall("w_array_ipnsort", args[1])
    when "w_array_dup"
      return ccall("w_array_dup", args[1])
    when "w_array_expose"
      return ccall("w_array_expose", args[1])
    when "w_array_fill"
      return ccall("w_array_fill", args[1], args[2])
    when "w_array_view"
      return ccall("w_array_view", args[1], args[2], args[3])
    when "w_array_cross_float"
      return ccall("w_array_cross_float", args[1], args[2])
    when "w_array_scale_float"
      return ccall("w_array_scale_float", args[1], args[2])
    when "w_array_scale_float_bang"
      return ccall("w_array_scale_float_bang", args[1], args[2])
    when "w_array_matvec_i8"
      return ccall("w_array_matvec_i8", args[1], args[2], args[3], args[4])
    when "w_array_matmul_i8"
      return ccall("w_array_matmul_i8", args[1], args[2], args[3], args[4], args[5])

    # -- Array#to_f64 / #to_f32 (core/array.w; %f64[…]/%f32[…] desugar) --
    when "w_array_to_f64"
      return ccall("w_array_to_f64", args[1])
    when "w_array_to_f32"
      return ccall("w_array_to_f32", args[1])

    # Canvas (core/canvas.w) draws through the CoreGraphics/CoreText bridge in
    # runtime/quartz.c, which only compiled programs link — like Metal.
    if cname.starts_with?("w_cg_")
      raise "Canvas is compiled-only: [cname] belongs to the CoreGraphics/CoreText bridge (runtime/quartz.c), which the tree-walking interpreter cannot call; run the program compiled (bin/tungsten file.w) instead of with --interpret"
    # core/media encodes and muxes through runtime/media (VideoToolbox and
    # AVFoundation), which only compiled programs link.
    if cname.starts_with?("w_media_")
      raise "media is compiled-only: [cname] belongs to the VideoToolbox/AVFoundation bridge (runtime/media), which the tree-walking interpreter cannot call; run the program compiled (bin/tungsten file.w) instead of with --interpret"
    # core/credentials: AuthenticationServices and the Keychain.
    if cname.starts_with?("w_cred_")
      raise "credentials is compiled-only: [cname] belongs to the AuthenticationServices and Keychain bridge, which the tree-walking interpreter cannot call; run the program compiled (bin/tungsten file.w) instead of with --interpret"
    raise "Unsupported ccall '[cname]' in interpreter"

  -> interpreted_thread?(value)
    if type(value) != "Hash" || !value.has_key?(:rt) || value[:rt] != :object
      return false
    value[:w_class] != nil && value[:w_class][:name] == "Thread" && value[:ivars].has_key?("@__thread_result")

  # Raw-returning C helpers need an explicit tree-walker bridge. Keep this
  # allowlisted like dispatch_interpreted_ccall: eval mode must not turn an
  # arbitrary source-level string into an unrestricted native call.
  -> dispatch_interpreted_ccall_nobox(args)
    if args.size() == 0
      raise "ccall_nobox requires a runtime function name"
    if @sandboxed
      raise_typed("SecurityError", "sandbox: ccall_nobox is not available")
    cname = "" + args[0]
    case cname
    when "w_slab_is_frozen"
      if args.size() != 1
        raise "w_slab_is_frozen expects no arguments"
      return ccall("w_int", ccall_nobox("w_slab_is_frozen"))
    when "w_numeric_to_i64"
      if args.size() != 2
        raise "w_numeric_to_i64 expects one argument"
      # The native helper returns an unboxed int64_t. Rebox it explicitly so
      # the interpreter's value model receives an Integer rather than treating
      # the raw bits as an already-tagged WValue.
      return ccall("w_int", ccall_nobox("w_numeric_to_i64", args[1]))
    when "w_parser_chars_equal_ascii"
      if args.size() != 5
        raise "w_parser_chars_equal_ascii expects four arguments"
      off = ccall_nobox("w_numeric_to_i64", args[2]) ## i64
      len = ccall_nobox("w_numeric_to_i64", args[3]) ## i64
      return ccall("w_int", ccall_nobox("w_parser_chars_equal_ascii", args[1], off, len, args[4]))
    when "w_to_i64"
      if args.size() != 2
        raise "w_to_i64 expects one argument"
      # UUID#byte deliberately retains this narrower historical boundary:
      # Int and BigInt are accepted, while other numeric kinds are rejected.
      return ccall("w_int", ccall_nobox("w_to_i64", args[1]))
    when "w_u8_live_data_ptr"
      if args.size() != 2
        raise "w_u8_live_data_ptr expects one argument"
      # Preserve the raw pointer as an interpreter Integer. w_int promotes to
      # BigInt if it exceeds i48; raw_load/store convert it back explicitly.
      return ccall("w_int", ccall_nobox("w_u8_live_data_ptr", args[1]))
    when "w_stringy_c_length"
      if args.size() != 2
        raise "w_stringy_c_length expects one argument"
      # Rebox the raw strlen result for the tree walker's value model. The
      # native helper retains String/Symbol/rope validation and embedded-NUL
      # behavior, so eval and compiled Array#join cross the same boundary.
      return ccall("w_int", ccall_nobox("w_stringy_c_length", args[1]))
    when "w_string_byte_length"
      if args.size() != 2
        raise "w_string_byte_length expects one argument"
      # String#size/length source candidates use the exact stored-byte helper.
      # Rebox its raw i64 result for the tree walker's arbitrary-precision
      # Integer model, just as the compiled source body does explicitly.
      return ccall("w_int", ccall_nobox("w_string_byte_length", args[1]))
    when "w_string_data_ptr"
      if args.size() != 2
        raise "w_string_data_ptr expects one argument"
      # Raw byte pointer of a slab/heap String, reboxed like the u8 data-ptr
      # case above; raw_load/store convert it back explicitly.
      return ccall("w_int", ccall_nobox("w_string_data_ptr", args[1]))
    when "w_string_is_ascii"
      if args.size() != 2
        raise "w_string_is_ascii expects one argument"
      # Stored ASCII content flag (slab/heap/rope) for String#ascii?'s
      # non-inline arm; reboxed so the source body's `== 1` compares Ints.
      return ccall("w_int", ccall_nobox("w_string_is_ascii", args[1]))
    when "w_string_grapheme_next"
      if args.size() != 3
        raise "w_string_grapheme_next expects a receiver and a byte offset"
      gp = ccall_nobox("w_numeric_to_i64", args[2]) ## i64
      return ccall("w_int", ccall_nobox("w_string_grapheme_next", args[1], gp))
    when "w_string_first_byte"
      if args.size() != 2
        raise "w_string_first_byte expects one argument"
      return ccall("w_int", ccall_nobox("w_string_first_byte", args[1]))
    when "w_host_cache_bytes_extern"
      if args.size() != 2
        raise "w_host_cache_bytes_extern expects one argument"
      return ccall("w_int", ccall_nobox("w_host_cache_bytes_extern", args[1]))
    when "w_prime_test_i64"
      if args.size() != 2
        raise "w_prime_test_i64 expects one argument"
      pr_n = ccall_nobox("w_numeric_to_i64", args[1]) ## i64
      return ccall("w_int", ccall_nobox("w_prime_test_i64", pr_n))
    when "w_prime_test_i64_12k"
      if args.size() != 2
        raise "w_prime_test_i64_12k expects one argument"
      pr_n = ccall_nobox("w_numeric_to_i64", args[1]) ## i64
      return ccall("w_int", ccall_nobox("w_prime_test_i64_12k", pr_n))
    when "w_prime_test_i64_30k"
      if args.size() != 2
        raise "w_prime_test_i64_30k expects one argument"
      pr_n = ccall_nobox("w_numeric_to_i64", args[1]) ## i64
      return ccall("w_int", ccall_nobox("w_prime_test_i64_30k", pr_n))
    when "__w_bit_ctpop_u32"
      if args.size() != 2
        raise "__w_bit_ctpop_u32 expects one argument"
      x = args[1] & 0xFFFFFFFF
      count = 0
      while x != 0
        x = x & (x - 1)
        count += 1
      return count
    when "__w_u32_merge_count_raw"
      if args.size() != 6
        raise "__w_u32_merge_count_raw expects two arrays, two offsets, and a word count"
      # Eval mode has no raw-int local tier. Reuse the boxed semantic twin;
      # compiled code alone selects the raw-return ABI.
      return ccall("__w_u32_merge_count", args[1], args[2], args[3], args[4], args[5])
    when "__w_u32_copy_raw"
      if args.size() != 6
        raise "__w_u32_copy_raw expects two arrays, two offsets, and a word count"
      # Eval mode carries interpreted Integers as WValues. The native helper
      # performs the same array/range/overlap checks; rebox its raw
      # element-count return for the tree walker.
      doff = ccall_nobox("w_numeric_to_i64", args[2]) ## i64
      soff = ccall_nobox("w_numeric_to_i64", args[4]) ## i64
      words = ccall_nobox("w_numeric_to_i64", args[5]) ## i64
      return ccall("w_int", ccall_nobox(
        "__w_u32_copy_raw", args[1], doff, args[3], soff, words))
    when "__w_u32_andnot_count_raw"
      if args.size() != 6
        raise "__w_u32_andnot_count_raw expects two arrays, two offsets, and a word count"
      return ccall("__w_u32_andnot_count", args[1], args[2], args[3], args[4], args[5])
    when "__w_u32_subset_except_raw"
      if args.size() != 7
        raise "__w_u32_subset_except_raw expects two arrays, two offsets, a word count, and an ignored bit"
      aoff = ccall_nobox("w_numeric_to_i64", args[2]) ## i64
      boff = ccall_nobox("w_numeric_to_i64", args[4]) ## i64
      words = ccall_nobox("w_numeric_to_i64", args[5]) ## i64
      except = ccall_nobox("w_numeric_to_i64", args[6]) ## i64
      return ccall("w_int", ccall_nobox(
        "__w_u32_subset_except_raw", args[1], aoff, args[3], boff,
        words, except))
    when "__w_u32_subset_except_trusted_raw"
      if args.size() != 7
        raise "__w_u32_subset_except_trusted_raw expects two arrays, two offsets, a word count, and an ignored bit"
      # Eval mode does not rely on the native caller's layout proof: preserve
      # checked semantics while exposing the trusted symbol to compiled code.
      aoff = ccall_nobox("w_numeric_to_i64", args[2]) ## i64
      boff = ccall_nobox("w_numeric_to_i64", args[4]) ## i64
      words = ccall_nobox("w_numeric_to_i64", args[5]) ## i64
      except = ccall_nobox("w_numeric_to_i64", args[6]) ## i64
      return ccall("w_int", ccall_nobox(
        "__w_u32_subset_except_raw", args[1], aoff, args[3], boff,
        words, except))
    when "__w_bit_ctpop_u64"
      if args.size() != 2
        raise "__w_bit_ctpop_u64 expects one argument"
      # Built from i48-safe literals, NOT 0xFFFFFFFFFFFFFFFF: the C VM's
      # parser wraps >int64 hex literals while the native parser promotes
      # them to BigInt, so the bare literal lowers differently on the two
      # bootstrap hosts and breaks stage-1/stage-2 byte identity.
      x = args[1] & ((0xFFFFFFFF << 32) | 0xFFFFFFFF)
      count = 0
      while x != 0
        x = x & (x - 1)
        count += 1
      return count
    when "__w_bit_ctlz_u32"
      if args.size() != 2
        raise "__w_bit_ctlz_u32 expects one argument"
      x = args[1] & 0xFFFFFFFF
      return 32 if x == 0
      count = 0
      bit = 0x80000000
      while (x & bit) == 0
        bit = bit >> 1
        count += 1
      return count
    when "__w_bit_ctlz_u64"
      if args.size() != 2
        raise "__w_bit_ctlz_u64 expects one argument"
      x = args[1] & ((0xFFFFFFFF << 32) | 0xFFFFFFFF)
      return 64 if x == 0
      count = 0
      bit = 0x80000000 << 32
      while (x & bit) == 0
        bit = bit >> 1
        count += 1
      return count
    when "__w_bit_cttz_u32"
      if args.size() != 2
        raise "__w_bit_cttz_u32 expects one argument"
      x = args[1] & 0xFFFFFFFF
      return 32 if x == 0
      count = 0
      while (x & 1) == 0
        x = x >> 1
        count += 1
      return count
    when "__w_bit_cttz_u64"
      if args.size() != 2
        raise "__w_bit_cttz_u64 expects one argument"
      # Same i48-safe mask spelling as ctpop_u64 above (stage identity).
      x = args[1] & ((0xFFFFFFFF << 32) | 0xFFFFFFFF)
      return 64 if x == 0
      count = 0
      while (x & 1) == 0
        x = x >> 1
        count += 1
      return count

    raise "Unsupported ccall_nobox '[cname]' in interpreter"

  -> callable?(name)
    # Paren-less block-presence queries arrive as bare :var nodes; route them
    # to dispatch_bare_call's handler. `block_given?` remains a compatibility
    # alias for the Tungsten spelling, `block?`.
    if name in ("block?" "block_given?")
      return true
    if is_builtin?(name)
      return true
    if @env.defined?("__method__" + name)
      return true
    implicit_self_method(current_self(), name) != nil

  -> eval_ivar(node)
    obj = current_self()
    if obj == nil || type(obj) != "Hash" || !obj.has_key?(:rt) || obj[:rt] != :object
      raise "Instance variable outside of object context"
    name = ast_get(node, :name)
    if obj[:ivars].has_key?(name)
      return obj[:ivars][name]
    nil

  # Class variables (`@@name`). Stored on the WClass under :cvars (stripped
  # of the `@@` prefix). Resolve the owning class from the method being
  # executed, the class currently under definition, or a class-method self.
  -> cvar_owner_class
    m = @method_stack.last()
    if m != nil && m[:w_class] != nil
      return m[:w_class]
    s = current_self()
    if s != nil && type(s) == "Hash"
      if s.has_key?(:w_class)
        return s[:w_class]
      if s.has_key?(:rt) && s[:rt] == :class
        return s
    if @defining_class != nil
      return @defining_class
    nil

  -> cvar_key(name)
    if name.starts_with?("@@")
      return name.slice(2, name.size() - 2)
    name

  -> eval_cvar(node)
    w_class = cvar_owner_class()
    if w_class == nil
      raise "class variable outside of a class"
    key = cvar_key(ast_get(node, :name))
    if w_class[:cvars] == nil
      return nil
    w_class[:cvars][key]

  -> set_cvar(name, value)
    w_class = cvar_owner_class()
    if w_class == nil
      raise "class variable assignment outside of a class"
    if w_class[:cvars] == nil
      w_class[:cvars] = {}
    w_class[:cvars][cvar_key(name)] = value
    value

  -> interp_box_u64_from_signed(sv)
    if sv < 0
      one64 = 1
      return sv + (one64 << 64)
    sv

  -> interp_raw_load_bytes_u64(ptr_wv, off_wv, nbytes)
    ptr = ccall_nobox("w_to_u64", ptr_wv) ## i64
    off = ccall_nobox("w_to_u64", off_wv) ## i64
    nb = ccall_nobox("w_to_u64", nbytes) ## i64
    w = 0 ## i64
    k = (nb - 1) ## i64
    while k >= 0
      idx = (off + k) ## i64
      b = ccall_nobox("w_raw_load_u8", ptr, idx) ## i64
      w = ((w << 8) | (b & 255)) ## i64
      k = (k - 1) ## i64
    ccall("w_int", w)

  -> interp_raw_store_bytes_u64(ptr_wv, off_wv, val_wv, nbytes)
    ptr = ccall_nobox("w_to_u64", ptr_wv) ## i64
    off = ccall_nobox("w_to_u64", off_wv) ## i64
    val = ccall_nobox("w_to_u64", val_wv) ## i64
    nb = ccall_nobox("w_to_u64", nbytes) ## i64
    k = 0 ## i64
    while k < nb
      idx = (off + k) ## i64
      b = ((val >> (8 * k)) & 255) ## i64
      ccall_nobox("w_raw_store_u8", ptr, idx, b)
      k = (k + 1) ## i64
    nil

  -> interp_raw_view_info(w_class, field)
    cur = w_class
    while cur != nil
      if cur[:raw_view_layout] != nil && cur[:raw_view_layout].has_key?(field)
        return cur[:raw_view_layout][field]
      cur = cur[:parent]
    nil

  -> interp_raw_scalar_read(ptr_wv, off_wv, ftype)
    if ftype == "u8" || ftype == "bool"
      ptr = ccall_nobox("w_to_u64", ptr_wv) ## i64
      off = ccall_nobox("w_to_u64", off_wv) ## i64
      return ccall("w_int", ccall_nobox("w_raw_load_u8", ptr, off))
    if ftype == "i8"
      ptr = ccall_nobox("w_to_u64", ptr_wv) ## i64
      off = ccall_nobox("w_to_u64", off_wv) ## i64
      b = ccall_nobox("w_raw_load_u8", ptr, off) ## i64
      if b >= 128
        b = (b - 256) ## i64
      return ccall("w_int", b)
    if ftype == "u16"
      return interp_raw_load_bytes_u64(ptr_wv, off_wv, 2)
    if ftype == "i16"
      w = interp_raw_load_bytes_u64(ptr_wv, off_wv, 2)
      if w >= 32768
        return w - 65536
      return w
    if ftype == "u32"
      return interp_raw_load_bytes_u64(ptr_wv, off_wv, 4)
    if ftype == "i32"
      w = interp_raw_load_bytes_u64(ptr_wv, off_wv, 4)
      if w >= 2147483648
        return w - 4294967296
      return w
    if ftype == "u64"
      return interp_box_u64_from_signed(interp_raw_load_bytes_u64(ptr_wv, off_wv, 8))
    if ftype == "f32"
      return Float.from_u32_bits(interp_raw_load_bytes_u64(ptr_wv, off_wv, 4))
    if ftype == "f64"
      return Float.from_u64_bits(interp_raw_load_bytes_u64(ptr_wv, off_wv, 8))
    interp_raw_load_bytes_u64(ptr_wv, off_wv, 8)

  -> interp_raw_scalar_write(ptr_wv, off_wv, ftype, value)
    if ftype == "f32"
      fv = value.to_f()
      bits_wv = Float.to_u32_bits(fv)
      interp_raw_store_bytes_u64(ptr_wv, off_wv, bits_wv, 4)
      return Float.from_u32_bits(bits_wv)
    if ftype == "f64"
      fv = value.to_f()
      bits_wv = Float.to_u64_bits(fv)
      interp_raw_store_bytes_u64(ptr_wv, off_wv, bits_wv, 8)
      return fv
    if ftype == "u8" || ftype == "i8" || ftype == "bool"
      ptr = ccall_nobox("w_to_u64", ptr_wv) ## i64
      off = ccall_nobox("w_to_u64", off_wv) ## i64
      raw_v = ccall_nobox("w_to_u64", value) ## i64
      ccall_nobox("w_raw_store_u8", ptr, off, raw_v)
      return interp_raw_scalar_read(ptr_wv, off_wv, ftype)
    if ftype == "u16" || ftype == "i16"
      interp_raw_store_bytes_u64(ptr_wv, off_wv, value, 2)
      return interp_raw_scalar_read(ptr_wv, off_wv, ftype)
    if ftype == "u32" || ftype == "i32"
      interp_raw_store_bytes_u64(ptr_wv, off_wv, value, 4)
      return interp_raw_scalar_read(ptr_wv, off_wv, ftype)
    interp_raw_store_bytes_u64(ptr_wv, off_wv, value, 8)
    raw_v = ccall_nobox("w_to_u64", value) ## i64
    sv = ccall("w_int", raw_v)
    if ftype == "u64"
      return interp_box_u64_from_signed(sv)
    sv

  -> interp_raw_view_read_field(w_class, raw_ptr_wv, field)
    info = interp_raw_view_info(w_class, field)
    if info == nil
      raise "Unknown field '[field]' in " + w_class[:name] + " layout"
    interp_raw_scalar_read(raw_ptr_wv, info[:offset], info[:type])

  -> interp_raw_view_write_field(w_class, raw_ptr_wv, field, value)
    info = interp_raw_view_info(w_class, field)
    if info == nil
      raise "Unknown field '[field]' in " + w_class[:name] + " layout"
    interp_raw_scalar_write(raw_ptr_wv, info[:offset], info[:type], value)

  -> interp_raw_view_elem_spec(w_class, field)
    info = interp_raw_view_info(w_class, field)
    if info == nil
      return nil
    ft = info[:type]
    if ft == nil || ft.starts_with?("*")
      return nil
    br = ft.index("\[")
    if br == nil || !ft.ends_with?("\]")
      return nil
    elem = ft.slice(0, br)
    esize = interp_view_type_size(elem)
    [info[:offset], elem, esize]

  -> interp_raw_view_read_elem(w_class, raw_ptr_wv, field, index)
    spec = interp_raw_view_elem_spec(w_class, field)
    if spec == nil
      raise "Unknown inline array field '[field]' in " + w_class[:name] + " layout"
    elem_ty = spec[1] == "u64" ? "i64" : spec[1]
    interp_raw_scalar_read(raw_ptr_wv, spec[0] + index * spec[2], elem_ty)

  -> interp_raw_view_write_elem(w_class, raw_ptr_wv, field, index, value)
    spec = interp_raw_view_elem_spec(w_class, field)
    if spec == nil
      raise "Unknown inline array field '[field]' in " + w_class[:name] + " layout"
    elem_ty = spec[1] == "u64" ? "i64" : spec[1]
    interp_raw_scalar_write(raw_ptr_wv, spec[0] + index * spec[2], elem_ty, value)

  -> eval_gvar(node)
    name = ast_get(node, :name)
    current_method = @method_stack.last()
    if name == "$value" && current_method != nil && current_method[:w_class] != nil
      s_obj = current_self()
      if type(s_obj) == "Hash" && s_obj[:rt] == :object && s_obj[:raw_ptr] != nil
        return interp_box_u64_from_signed(ccall("w_int", ccall_nobox("w_to_u64", s_obj[:raw_ptr])))
      return ccall("w_u64", s_obj)
    if name.starts_with?("$") && current_method != nil && current_method[:w_class] != nil
      field = name.slice(1, name.size() - 1)
      s_obj = current_self()
      if type(s_obj) == "Hash" && s_obj[:rt] == :object && s_obj[:raw_ptr] != nil
        if interp_raw_view_info(s_obj[:w_class], field) != nil
          return interp_raw_view_read_field(s_obj[:w_class], s_obj[:raw_ptr], field)
      if native_data_field_supported?(current_method[:w_class], field)
        return ccall("w_native_data_field", s_obj, field)
    @globals[name]

  -> eval_view_field_var(node, env)
    recv = evaluate(ast_get(node, :receiver), env)
    field = ast_get(node, :field)
    if field == "value"
      if type(recv) == "Hash" && recv[:rt] == :object && recv[:raw_ptr] != nil
        return interp_box_u64_from_signed(ccall("w_int", ccall_nobox("w_to_u64", recv[:raw_ptr])))
      return ccall("w_u64", recv)
    if type(recv) == "Hash" && recv[:rt] == :object && recv[:raw_ptr] != nil
      return interp_raw_view_read_field(recv[:w_class], recv[:raw_ptr], field)
    primitive_class = primitive_runtime_class(recv)
    if primitive_class != nil
      if native_data_field_declared?(primitive_class, field)
        if native_data_field_supported?(primitive_class, field)
          return ccall("w_native_data_field", recv, field)
        raise "native data field '[field]' is unavailable in the interpreter"
    dispatch_method(recv, field, [], nil, env)

  -> eval_view_field_var_set(node, value, env)
    recv = evaluate(ast_get(node, :receiver), env)
    field = ast_get(node, :field)
    if type(recv) == "Hash" && recv[:rt] == :object && recv[:raw_ptr] != nil
      return interp_raw_view_write_field(recv[:w_class], recv[:raw_ptr], field, value)
    primitive_class = primitive_runtime_class(recv)
    if native_data_field_declared?(primitive_class, field)
      if native_data_field_writable?(primitive_class, field)
        return ccall("w_native_data_field_set", recv, field, value)
      raise "native data field '[field]' is not writable in the interpreter"
    raise "native data field '[field]' is unavailable in the interpreter"
